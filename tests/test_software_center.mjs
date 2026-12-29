import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";
import test from "node:test";

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const python = process.env.PYTHON || "python3";
const openUrl = "overlay/includes.chroot/usr/local/bin/ezhou-open-url";
const associations = "overlay/includes.chroot/usr/local/bin/ezhou-file-associations";
const policy = "overlay/includes.chroot/usr/local/share/ezhou/file-associations.json";
const debInstaller = "overlay/includes.chroot/usr/local/bin/ezhou-deb-install";
const finalizer = "overlay/includes.chroot/usr/local/bin/ezhou-package-finalize";
const pythonReady =
  spawnSync(python, ["--version"], { encoding: "utf8" }).status === 0;

function toPosix(value) {
  return value.replaceAll("\\", "/");
}

function runPython(script, args, extraEnv = {}) {
  return spawnSync(python, [path.join(rootDir, script), ...args], {
    cwd: rootDir,
    encoding: "utf8",
    env: {
      ...process.env,
      PYTHONIOENCODING: "utf-8",
      ...extraEnv,
    },
  });
}

function fakeDesktop(id, name, mimeTypes, execCommand) {
  return [
    "[Desktop Entry]",
    "Type=Application",
    `Name=${name}`,
    `Exec=${execCommand}`,
    `MimeType=${mimeTypes}`,
    "",
  ].join("\n");
}

test("browser desktop entry passes the URL through the canonical opener", () => {
  const entry = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/share/applications/ezhou-browser.desktop"),
    "utf8",
  );
  assert.match(entry, /^Exec=\/usr\/local\/bin\/ezhou-open-url %U$/m);
  assert.doesNotMatch(entry, /^Exec=.*\/usr\/bin\/chromium/m);

  const opener = fs.readFileSync(path.join(rootDir, openUrl), "utf8");
  assert.match(opener, /--password-store=basic/);
  assert.match(opener, /os\.execv\(/);
  assert.match(opener, /nargs="\*"/);
});

test("duplicate browser launchers are hidden and bookmarks are Ezhou-only", () => {
  const portal = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/share/applications/ezhou-portal.desktop"),
    "utf8",
  );
  assert.match(portal, /^NoDisplay=true$/m);
  const stockChromium = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/share/applications/chromium.desktop"),
    "utf8",
  );
  assert.match(stockChromium, /^Hidden=true$/m);
  const policy = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/etc/chromium/policies/managed/ezhou.json"),
    "utf8",
  );
  assert.match(policy, /"ManagedBookmarks"/);
  assert.match(policy, /"EditBookmarksEnabled": false/);
  assert.match(policy, /__EZHOU_DOMAIN__\//);
  const initialBookmarks = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/share/ezhou/initial_bookmarks.html"),
    "utf8",
  );
  assert.doesNotMatch(initialBookmarks, /<A\s/i);
});

test("r46: browser preload is memory-gated, low-priority and shares startup flags", () => {
  const preload = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-browser-preload"),
    "utf8",
  );
  assert.match(preload, /min_mem_kb=3300000/);
  assert.match(preload, /MemTotal:/);
  assert.match(preload, /oom_score_adj/);
  assert.match(preload, /nice -n 10/);
  assert.match(preload, /--no-startup-window/);
  for (const flag of [
    "--disable-background-networking",
    "--disable-component-update",
    "--disable-sync",
    "--disable-breakpad",
    "--metrics-recording-only",
    "--no-pings",
  ]) {
    assert.ok(preload.includes(flag), `preload must use ${flag}`);
  }
  const autostart = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/xdg/autostart/ezhou-browser-preload.desktop",
    ),
    "utf8",
  );
  assert.match(autostart, /^Exec=\/usr\/local\/bin\/ezhou-browser-preload$/m);
  assert.match(autostart, /^OnlyShowIn=KDE;$/m);
  assert.match(autostart, /^X-KDE-autostart-after=panel$/m);
  assert.match(autostart, /^NoDisplay=true$/m);
  assert.match(preload, /pgrep -u "\$\(id -u\)" -x chromium/);
});

test(
  "URL normalization preserves escapes and encodes an IRI exactly once",
  { skip: !pythonReady },
  () => {
    const inputs = [
      "https://example.com/中文 空格?q=中文&x=%E4%B8%AD",
      "https://example.com/a%20b",
      "https://example.com/a+b?x=1&y=2#片段",
      "https://例子.测试/路径",
      "https://example.com/100%25",
    ];
    const result = runPython(openUrl, ["--normalize", ...inputs]);
    assert.equal(result.status, 0, result.stderr);
    const lines = result.stdout.trim().split(/\r?\n/);
    assert.deepEqual(lines, [
      "https://example.com/%E4%B8%AD%E6%96%87%20%E7%A9%BA%E6%A0%BC?q=%E4%B8%AD%E6%96%87&x=%E4%B8%AD",
      "https://example.com/a%20b",
      "https://example.com/a+b?x=1&y=2#%E7%89%87%E6%AE%B5",
      "https://xn--fsqu00a.xn--0zwm56d/%E8%B7%AF%E5%BE%84",
      "https://example.com/100%25",
    ]);
    for (const line of lines) {
      assert.doesNotMatch(line, /%25(?:[0-9A-Fa-f]{2})/);
    }

    const rejected = runPython(openUrl, ["--normalize", "file:///etc/passwd"]);
    assert.notEqual(rejected.status, 0);
  },
);

test(
  "URL opener uses argv and never a shell command string",
  { skip: !pythonReady || process.platform === "win32" },
  () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-open-url-"));
    try {
      const argvFile = path.join(root, "argv.txt");
      const browser = path.join(root, "fake-browser");
      fs.writeFileSync(
        browser,
        `#!/bin/sh\nprintf '%s\\n' "$@" > "$EZHOU_ARGV_FILE"\n`,
      );
      fs.chmodSync(browser, 0o755);
      const result = runPython(
        openUrl,
        ["https://example.com/中文 空格?q=100%&x=%E4%B8%AD"],
        { EZHOU_BROWSER: browser, EZHOU_ARGV_FILE: argvFile },
      );
      assert.equal(result.status, 0, result.stderr);
      const args = fs.readFileSync(argvFile, "utf8").trim().split(/\r?\n/);
      assert.deepEqual(args, [
        "--no-first-run",
        "--no-default-browser-check",
        "--password-store=basic",
        "--disable-background-networking",
        "--disable-component-update",
        "--disable-default-apps",
        "--disable-sync",
        "--disable-domain-reliability",
        "--disable-client-side-phishing-detection",
        "--disable-breakpad",
        "--metrics-recording-only",
        "--no-pings",
        "https://example.com/%E4%B8%AD%E6%96%87%20%E7%A9%BA%E6%A0%BC?q=100%25&x=%E4%B8%AD",
      ]);

      const desktopLaunch = runPython(openUrl, [], {
        EZHOU_BROWSER: browser,
        EZHOU_ARGV_FILE: argvFile,
      });
      assert.equal(desktopLaunch.status, 0, desktopLaunch.stderr);
      const desktopArgs = fs
        .readFileSync(argvFile, "utf8")
        .trim()
        .split(/\r?\n/);
      assert.deepEqual(desktopArgs, [
        "--no-first-run",
        "--no-default-browser-check",
        "--password-store=basic",
        "--disable-background-networking",
        "--disable-component-update",
        "--disable-default-apps",
        "--disable-sync",
        "--disable-domain-reliability",
        "--disable-client-side-phishing-detection",
        "--disable-breakpad",
        "--metrics-recording-only",
        "--no-pings",
      ]);
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  },
);

test(
  "association resolver fills only missing defaults and respects user choices",
  { skip: !pythonReady },
  () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-associations-"));
    try {
      const home = path.join(root, "home");
      const config = path.join(root, "config");
      const applications = path.join(home, ".local", "share", "applications");
      fs.mkdirSync(applications, { recursive: true });
      fs.mkdirSync(config, { recursive: true });
      const execCommand = toPosix(python);
      const apps = [
        ["vlc.desktop", "VLC", "audio/mpeg;video/mp4;"],
        ["org.kde.gwenview.desktop", "Gwenview", "image/jpeg;image/png;"],
        [
          "okularApplication_pdf.desktop",
          "Okular PDF",
          "application/pdf;",
          "NoDisplay=true\n",
        ],
        [
          "com.wps.Office.desktop",
          "WPS Office",
          "application/msword;application/vnd.openxmlformats-officedocument.wordprocessingml.document;application/vnd.ms-excel;application/vnd.openxmlformats-officedocument.spreadsheetml.sheet;application/vnd.ms-powerpoint;application/vnd.openxmlformats-officedocument.presentationml.presentation;",
        ],
        ["my-custom.desktop", "My Viewer", "image/jpeg;"],
        ["user-preferred.desktop", "User Preferred", "video/mp4;"],
        ["other-audio.desktop", "Other Audio", "audio/mpeg;"],
      ];
      for (const [id, name, mimes, extra = ""] of apps) {
        fs.writeFileSync(
          path.join(applications, id),
          fakeDesktop(id, name, mimes, execCommand) + extra,
        );
      }
      fs.writeFileSync(
        path.join(config, "mimeapps.list"),
        [
          "[Default Applications]",
          "image/jpeg=my-custom.desktop",
          "",
          "[Added Associations]",
          "video/mp4=user-preferred.desktop",
          "",
          "[Removed Associations]",
          "audio/mpeg=vlc.desktop",
          "",
        ].join("\n"),
      );
      const env = {
        XDG_CONFIG_HOME: config,
        XDG_DATA_HOME: path.join(home, ".local", "share"),
        XDG_CONFIG_DIRS: path.join(root, "empty-config"),
        XDG_DATA_DIRS: path.join(root, "empty-data"),
        XDG_CURRENT_DESKTOP: "KDE",
        EZHOU_ASSOCIATION_POLICY: path.join(rootDir, policy),
        LANG: "zh_CN.UTF-8",
      };
      const result = runPython(associations, ["--apply", "--scope", "user"], env);
      assert.equal(result.status, 0, result.stderr);
      const configured = fs.readFileSync(path.join(config, "mimeapps.list"), "utf8");
      assert.match(configured, /^audio\/mpeg=other-audio\.desktop$/m);
      assert.match(configured, /^video\/mp4=user-preferred\.desktop$/m);
      assert.match(configured, /^image\/png=org\.kde\.gwenview\.desktop$/m);
      assert.match(configured, /^application\/pdf=okularApplication_pdf\.desktop$/m);
      assert.match(
        configured,
        /^application\/vnd\.openxmlformats-officedocument\.wordprocessingml\.document=com\.wps\.Office\.desktop$/m,
      );
      assert.match(configured, /^image\/jpeg=my-custom\.desktop$/m);

      const shown = runPython(associations, ["--show", "--mime", "audio/mpeg"], env);
      assert.equal(shown.status, 0, shown.stderr);
      assert.match(shown.stdout, /other-audio\.desktop/);

      const reset = runPython(associations, ["--reset", "image/jpeg"], env);
      assert.equal(reset.status, 0, reset.stderr);
      const afterReset = fs.readFileSync(path.join(config, "mimeapps.list"), "utf8");
      assert.doesNotMatch(afterReset, /^image\/jpeg=/m);
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  },
);

test("deb installer and post-install integration entries are wired", () => {
  const debDesktop = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/share/applications/ezhou-deb-install.desktop"),
    "utf8",
  );
  assert.match(debDesktop, /^Exec=\/usr\/local\/bin\/ezhou-deb-install --gui %F$/m);
  assert.match(
    debDesktop,
    /^MimeType=application\/vnd\.debian\.binary-package;application\/x-debian-package;application\/x-deb;$/m,
  );
  assert.ok(
    fs.existsSync(
      path.join(
        rootDir,
        "overlay/includes.chroot/etc/apt/apt.conf.d/99ezhou-package-finalize",
      ),
    ),
  );
  const installer = fs.readFileSync(path.join(rootDir, debInstaller), "utf8");
  assert.match(installer, /install-local/);
  assert.match(installer, /dpkg-query/);
  assert.match(installer, /ezhou-package-finalize/);
  assert.doesNotMatch(installer, /dpkg\s+-i/);
  assert.match(installer, /class _Progress/);
  assert.match(installer, /def _run_streaming/);
  assert.doesNotMatch(installer, /--passivepopup/);
  assert.doesNotMatch(installer, /_notify\(/);
  assert.doesNotMatch(installer, /progress\.text\(/);
  assert.match(installer, /if not gui and not args\.yes and not _confirm\(/);
  assert.match(installer, /def _desktop_entry_matches\(/);
  assert.match(installer, /_desktop_program_tokens\(fields\)/);
  assert.match(installer, /progress\.percent\(90\)/);
  assert.doesNotMatch(
    installer,
    /_message\(\s*gui,\s*"info",\s*"安装 deb",/s,
    "r48: success must use a non-blocking notification instead of a log dialog",
  );
  const finalizeSource = fs.readFileSync(path.join(rootDir, finalizer), "utf8");
  assert.match(finalizeSource, /readelf/);
  assert.match(finalizeSource, /ldconfig/);
  assert.match(finalizeSource, /TryExec/);
  assert.match(finalizeSource, /install ok installed/);
  const progressHelper = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou-deb-progress"),
    "utf8",
  );
  assert.match(progressHelper, /QProgressBar/);
  assert.match(progressHelper, /setRange\(0, 0\)/);
  assert.match(progressHelper, /setTextVisible\(True\)/);
  assert.match(progressHelper, /setFormat\("%p%"\)/);
  assert.doesNotMatch(progressHelper, /startswith\("text "\)/);
  assert.match(progressHelper, /percent /);
});

test(
  "deb installer asks PackageKit to install the local file and then finalizes it",
  { skip: !pythonReady || process.platform === "win32" },
  () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-deb-"));
    try {
      const bin = path.join(root, "bin");
      fs.mkdirSync(bin, { recursive: true });
      const pkconLog = path.join(root, "pkcon.log");
      const finalizeLog = path.join(root, "finalize.log");
      const writeExecutable = (name, body) => {
        const file = path.join(bin, name);
        fs.writeFileSync(file, body);
        fs.chmodSync(file, 0o755);
      };
      writeExecutable(
        "dpkg-deb",
        `#!/bin/sh
case "$3" in
  Package) echo demo-pkg ;;
  Version) echo 1.0 ;;
  Architecture) echo all ;;
  Depends|Recommends) echo "" ;;
  *) exit 1 ;;
esac
`,
      );
      writeExecutable(
        "dpkg",
        `#!/bin/sh
case "$1" in
  --print-architecture) echo amd64 ;;
  --print-foreign-architectures) echo "" ;;
  *) exit 1 ;;
esac
`,
      );
      writeExecutable(
        "apt-get",
        `#!/bin/sh
echo "0 upgraded, 0 newly installed, 0 to remove"
exit 0
`,
      );
      writeExecutable(
        "pkcon",
        `#!/bin/sh
printf '%s\\n' "$*" >> "${toPosix(pkconLog)}"
exit 0
`,
      );
      writeExecutable(
        "dpkg-query",
        `#!/bin/sh
case "$1" in
  -W) echo "install ok installed" ;;
  -L) exit 0 ;;
  *) exit 1 ;;
esac
`,
      );
      writeExecutable(
        "fake-finalize",
        `#!/bin/sh
printf '%s\\n' "$*" >> "${toPosix(finalizeLog)}"
exit 0
`,
      );
      const deb = path.join(root, "demo.deb");
      fs.writeFileSync(deb, "not a real package");
      const result = runPython(debInstaller, ["--cli", "--yes", deb], {
        PATH: `${bin}:/usr/bin:/bin`,
        EZHOU_PACKAGE_FINALIZE: path.join(bin, "fake-finalize"),
        XDG_CACHE_HOME: path.join(root, "cache"),
      });
      assert.equal(result.status, 0, result.stderr);
      assert.match(
        fs.readFileSync(pkconLog, "utf8"),
        /-p -y --allow-untrusted install-local .*demo\.deb/,
      );
      assert.match(fs.readFileSync(finalizeLog, "utf8"), /--package demo-pkg/);
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  },
);

test(
  "r53: deb installer falls back to privileged apt-get when PackageKit fails",
  { skip: !pythonReady || process.platform === "win32" },
  () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-deb-fallback-"));
    try {
      const bin = path.join(root, "bin");
      fs.mkdirSync(bin, { recursive: true });
      const pkexecLog = path.join(root, "pkexec.log");
      const helperLog = path.join(root, "helper.log");
      const finalizeLog = path.join(root, "finalize.log");
      const writeExecutable = (name, body) => {
        const file = path.join(bin, name);
        fs.writeFileSync(file, body);
        fs.chmodSync(file, 0o755);
      };
      writeExecutable(
        "dpkg-deb",
        `#!/bin/sh
case "$3" in
  Package) echo demo-pkg ;;
  Version) echo 1.0 ;;
  Architecture) echo all ;;
  Depends|Recommends) echo "" ;;
  *) exit 1 ;;
esac
`,
      );
      writeExecutable(
        "dpkg",
        `#!/bin/sh
case "$1" in
  --print-architecture) echo amd64 ;;
  --print-foreign-architectures) echo "" ;;
  *) exit 1 ;;
esac
`,
      );
      writeExecutable("apt-get", `#!/bin/sh\necho "0 upgraded, 0 newly installed, 0 to remove"\nexit 0\n`);
      writeExecutable(
        "pkcon",
        `#!/bin/sh
echo "Status: Waiting in queue" >&2
echo "Transaction failed: simulated package failure" >&2
exit 7
`,
      );
      const helper = path.join(bin, "fake-apt-install");
      writeExecutable(
        "fake-apt-install",
        `#!/bin/sh
printf '%s\\n' "$*" >> "${toPosix(helperLog)}"
echo "Setting up demo-pkg ..."
exit 0
`,
      );
      writeExecutable(
        "pkexec",
        `#!/bin/sh
printf '%s\\n' "$*" >> "${toPosix(pkexecLog)}"
exec "$@"
`,
      );
      writeExecutable(
        "dpkg-query",
        `#!/bin/sh
case "$1" in
  -W) echo "install ok installed" ;;
  -L) exit 0 ;;
  *) exit 1 ;;
esac
`,
      );
      writeExecutable(
        "fake-finalize",
        `#!/bin/sh
printf '%s\\n' "$*" >> "${toPosix(finalizeLog)}"
exit 0
`,
      );
      const deb = path.join(root, "demo.deb");
      fs.writeFileSync(deb, "not a real package");
      const cache = path.join(root, "cache");
      const result = runPython(debInstaller, ["--cli", "--yes", deb], {
        PATH: `${bin}:/usr/bin:/bin`,
        EZHOU_APT_HELPER: helper,
        EZHOU_PACKAGE_FINALIZE: path.join(bin, "fake-finalize"),
        XDG_CACHE_HOME: cache,
      });
      assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
      assert.match(fs.readFileSync(pkexecLog, "utf8"), /install .*demo\.deb/);
      assert.match(fs.readFileSync(helperLog, "utf8"), /^install .*demo\.deb$/m);
      const logs = fs.readdirSync(path.join(cache, "ezhou-software"));
      assert.equal(logs.length, 1);
      const logText = fs.readFileSync(
        path.join(cache, "ezhou-software", logs[0]),
        "utf8",
      );
      assert.match(logText, /PackageKit failed \(exit 7\); falling back to system apt/);
      assert.match(logText, /Transaction failed: simulated package failure/);
      assert.match(logText, /system apt fallback succeeded/);
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  },
);

test("the image removes LibreOffice and offers WPS in a Chinese Discover catalog", () => {
  const packages = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0001-ezhou-packages.hook.chroot"),
    "utf8",
  );
  assert.doesNotMatch(packages, /^\s*libreoffice-/m);
  assert.match(packages, /^\s*plasma-discover-common \\$/m);
  assert.match(packages, /^\s*fonts-wqy-microhei \\$/m);
  assert.match(packages, /^\s*fonts-wqy-zenhei \\$/m);
  assert.match(packages, /^\s*apt-config-icons \\$/m);
  assert.match(packages, /^\s*python3-pyqt6 \\$/m);
  assert.match(packages, /^\s*unattended-upgrades \\$/m);

  const catalogHook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0115-ezhou-app-catalog.hook.chroot"),
    "utf8",
  );
  assert.doesNotMatch(catalogHook, /flatpak install/);
  assert.doesNotMatch(catalogHook, /flatpak info/);
  assert.match(catalogHook, /com\.wps\.Office/);
  assert.match(catalogHook, /com\.tencent\.WeChat/);
  assert.match(catalogHook, /com\.visualstudio\.code/);
  assert.match(catalogHook, /ai\.jan\.Jan/);
  assert.match(catalogHook, /ai\.lmstudio\.lm-studio/);

  const fonts = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/fonts/conf.d/69-ezhou-wps-fonts.conf",
    ),
    "utf8",
  );
  assert.match(fonts, /Microsoft YaHei/);
  assert.match(fonts, /SimSun/);
  assert.match(fonts, /Noto Sans CJK SC/);
  assert.match(fonts, /Noto Serif CJK SC/);

  const appCenter = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/share/applications/ezhou-app-center.desktop",
    ),
    "utf8",
  );
  assert.match(appCenter, /^Exec=\/usr\/local\/bin\/ezhou-app-center$/m);
  const appCenterLauncher = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/bin/ezhou-app-center",
    ),
    "utf8",
  );
  assert.match(
    appCenterLauncher,
    /setdefault\("LANGUAGE", "zh_CN:zh:en"\)/,
  );
  assert.match(appCenterLauncher, /ezhou_store_catalog/);
  assert.match(appCenterLauncher, /class StoreWindow/);
  assert.match(appCenterLauncher, /QProgressBar/);
  assert.match(appCenterLauncher, /"安装"/);
  assert.match(appCenterLauncher, /"卸载"/);
  assert.doesNotMatch(
    appCenterLauncher,
    /AboutPage|UpdatesPage|plasma-discover/,
    "r47: the store must not expose Discover Home/Updates/Settings/About pages",
  );
  // The live ISO's root filesystem is a RAM tmpfs; a large Flatpak (WPS Office
  // is ~1.4 GiB installed) can exhaust it and freeze the desktop. The launcher
  // warns low-memory live sessions, and the boot-time memory service grows the
  // live overlay + adds zram swap; installed systems (no /run/live/overlay) are
  // unaffected.
  assert.match(appCenterLauncher, /ezhou-live-memory/);
  assert.match(appCenterLauncher, /mountpoint", "-q", "\/run\/live\/overlay"/);
  const catalogModule = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou_store_catalog.py"),
    "utf8",
  );
assert.match(
  catalogModule,
  /\/var\/cache\/swcatalog\/xml\/\*\.xml\.gz/,
  "r48: AppStream 1.0 apt cache under /var/cache/swcatalog/xml must be read",
);
assert.match(catalogModule, /^def flatpak_appstream_paths\(/m);
assert.match(catalogModule, /store-catalog\.json/);
assert.match(catalogModule, /^def _load_bundled_catalog\(/m);
const storeCatalogHook = fs.readFileSync(
  path.join(rootDir, "overlay/hooks/normal/0116-ezhou-store-catalog.hook.chroot"),
  "utf8",
);
assert.match(storeCatalogHook, /ezhou-build-store-catalog\.py/);
assert.match(storeCatalogHook, /store-catalog\.json/);
assert.match(storeCatalogHook, /too small or missing a source/);
assert.match(packages, /^\s*python3-yaml \\$/m);
const builder = fs.readFileSync(
  path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou-build-store-catalog.py"),
  "utf8",
);
assert.match(builder, /_from_dep11/);
assert.match(builder, /_from_flatpak/);
assert.match(builder, /flatpak_appstream_paths/);
const verifyStoreSource = fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8");
assert.match(verifyStoreSource, /bundled store catalog is populated/);
  const liveMemory = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou-live-memory"),
    "utf8",
  );
  assert.match(liveMemory, /zramctl --find/);
  assert.match(liveMemory, /mount -o remount,size=/);
  assert.match(liveMemory, /\[ -d \/run\/live\/overlay \] \|\| exit 0/);
  assert.match(
    fs.readFileSync(
      path.join(rootDir, "overlay/hooks/normal/0180-ezhou-live-memory.hook.chroot"),
      "utf8",
    ),
    /ln -sfn \.\.\/ezhou-live-memory\.service/,
  );

  const policy = JSON.parse(
    fs.readFileSync(
      path.join(
        rootDir,
        "overlay/includes.chroot/usr/local/share/ezhou/file-associations.json",
      ),
      "utf8",
    ),
  );
  const officeRule = policy.rules.find((rule) =>
    rule.match.includes("application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
  );
  assert.equal(officeRule.prefer[0], "com.wps.Office.desktop");
});

test("r47: background updates are automatic and the store has no manual update page", () => {
  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0192-ezhou-auto-upgrade.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /APT::Periodic::Update-Package-Lists "1"/);
  assert.match(hook, /APT::Periodic::Unattended-Upgrade "1"/);
  assert.match(hook, /apt-daily-upgrade\.timer/);
  assert.match(hook, /Unattended-Upgrade::Automatic-Reboot "false"/);
  assert.match(hook, /Unattended-Upgrade::Origins-Pattern/);
  assert.match(hook, /ezhou-flatpak-update\.timer/);
  const timer = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/systemd/system/ezhou-flatpak-update.timer",
    ),
    "utf8",
  );
  assert.match(timer, /^OnCalendar=weekly$/m);
  const service = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/systemd/system/ezhou-flatpak-update.service",
    ),
    "utf8",
  );
  assert.match(service, /^Nice=15$/m);
  const updater = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/libexec/ezhou-flatpak-update",
    ),
    "utf8",
  );
  assert.match(updater, /flatpak update -y --system --noninteractive/);
});

test("r47: deb installer creates a Desktop shortcut for a newly installed application", { skip: !pythonReady || process.platform === "win32" }, () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-deb-shortcut-"));
  try {
    const bin = path.join(root, "bin");
    const apps = path.join(root, "apps");
    const desktop = path.join(root, "Desktop");
    fs.mkdirSync(bin, { recursive: true });
    fs.mkdirSync(apps, { recursive: true });
    const writeExecutable = (name, body) => {
      const file = path.join(bin, name);
      fs.writeFileSync(file, body);
      fs.chmodSync(file, 0o755);
    };
    const appDesktop = path.join(apps, "wechat.desktop");
    fs.writeFileSync(
      appDesktop,
      "[Desktop Entry]\nType=Application\nName=WeChat\nName[zh_CN]=微信\nExec=/opt/wechat/wechat %U\nIcon=wechat\nCategories=Network;Chat;\n",
    );
    fs.writeFileSync(
      path.join(apps, "wechat-helper.desktop"),
      "[Desktop Entry]\nType=Application\nName=Helper\nExec=/opt/wechat/helper\nNoDisplay=true\n",
    );
    const pkconLog = path.join(root, "pkcon.log");
    const finalizeLog = path.join(root, "finalize.log");
    writeExecutable(
      "dpkg-deb",
      `#!/bin/sh
case "$3" in
  Package) echo demo-wechat ;;
  Version) echo 1.0 ;;
  Architecture) echo all ;;
  Depends|Recommends) echo "" ;;
  *) exit 1 ;;
esac
`,
    );
    writeExecutable(
      "dpkg",
      `#!/bin/sh
case "$1" in
  --print-architecture) echo amd64 ;;
  --print-foreign-architectures) echo "" ;;
  *) exit 1 ;;
esac
`,
    );
    writeExecutable("apt-get", `#!/bin/sh\nexit 0\n`);
    writeExecutable(
      "pkcon",
      `#!/bin/sh\nprintf '%s\\n' "$*" >> "${toPosix(pkconLog)}"\nexit 0\n`,
    );
    writeExecutable(
      "dpkg-query",
      `#!/bin/sh
case "$1" in
  -W) echo "install ok installed" ;;
  -L) printf '%s\\n' "${toPosix(appDesktop)}" "${toPosix(path.join(apps, "wechat-helper.desktop"))}" ;;
  *) exit 1 ;;
esac
`,
    );
    writeExecutable("xdg-user-dir", `#!/bin/sh\necho "${toPosix(desktop)}"\n`);
    writeExecutable(
      "fake-finalize",
      `#!/bin/sh\nprintf '%s\\n' "$*" >> "${toPosix(finalizeLog)}"\nexit 0\n`,
    );
    const deb = path.join(root, "demo.deb");
    fs.writeFileSync(deb, "not a real package");
    const result = runPython(debInstaller, ["--cli", "--yes", deb], {
      PATH: `${bin}:/usr/bin:/bin`,
      EZHOU_PACKAGE_FINALIZE: path.join(bin, "fake-finalize"),
      EZHOU_DESKTOP_ENTRY_ROOTS: apps,
      EZHOU_SKIP_FINALIZE: "1",
      XDG_CACHE_HOME: path.join(root, "cache"),
    });
    assert.equal(result.status, 0, result.stderr);
    const shortcut = path.join(desktop, "wechat.desktop");
    assert.ok(fs.existsSync(shortcut), "WeChat must get a Desktop shortcut");
    assert.match(fs.readFileSync(shortcut, "utf8"), /^Name\[zh_CN\]=微信$/m);
    assert.ok((fs.statSync(shortcut).mode & 0o111) !== 0, "desktop shortcut must be executable");
    assert.equal(
      fs.existsSync(path.join(desktop, "wechat-helper.desktop")),
      false,
      "NoDisplay helper entries must not create Desktop icons",
    );
    assert.match(result.stdout, /已创建桌面图标：1/);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test(
  "r47: AppStream catalog parser reads localized names, categories and install origins",
  { skip: !pythonReady },
  () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-catalog-"));
    try {
      const xml = path.join(root, "apt.xml");
      const flatXml = path.join(root, "flatpak.xml");
      const modulePath = path.join(
        rootDir,
        "overlay/includes.chroot/usr/local/libexec/ezhou_store_catalog.py",
      );
      fs.writeFileSync(
        xml,
        `<?xml version="1.0"?><components>
<component type="desktop-application">
  <id>org.example.Editor.desktop</id><pkgname>example-editor</pkgname>
  <name>Example Editor</name><name xml:lang="zh_CN">示例编辑器</name>
  <summary>Edit things</summary><summary xml:lang="zh_CN">编辑文件</summary>
  <categories><category>Development</category><category>Utility</category></categories>
  <icon type="stock">example-editor</icon>
  <description><p>Hello</p></description>
</component>
<component type="addon"><id>not-an-app</id><name>Not an app</name></component>
</components>`,
      );
      fs.writeFileSync(
        flatXml,
        `<?xml version="1.0"?><components>
<component type="desktop-application">
  <id>com.tencent.WeChat.desktop</id>
  <name>WeChat</name><name xml:lang="zh_CN">微信</name>
  <categories><category>Network</category></categories>
  <bundle type="flatpak">app/com.tencent.WeChat/x86_64/stable</bundle>
</component>
</components>`,
      );
      const code = [
        "import json, sys",
        `sys.path.insert(0, ${JSON.stringify(path.dirname(modulePath))})`,
        "import ezhou_store_catalog as c",
        `apps = c.load_apps([(c.Path(${JSON.stringify(xml)}), "apt"), (c.Path(${JSON.stringify(flatXml)}), "flatpak")], {"example-editor"}, {"com.tencent.WeChat"})`,
        "print(json.dumps([{ 'id': a.id, 'name': a.name, 'cat': a.category_label(), 'pkg': a.pkgname, 'origin': a.origin, 'app_id': a.app_id, 'installed': a.installed } for a in apps], ensure_ascii=False))",
      ].join("\n");
      const result = spawnSync(python, ["-c", code], {
        encoding: "utf8",
        env: { ...process.env, PYTHONIOENCODING: "utf-8", PYTHONUTF8: "1" },
      });
      assert.equal(result.status, 0, result.stderr);
      const apps = JSON.parse(result.stdout);
      assert.equal(apps.length, 2, "addon components must be skipped");
      const editor = apps.find((app) => app.id === "org.example.Editor.desktop");
      assert.equal(editor.name, "示例编辑器");
      assert.equal(editor.cat, "开发");
      assert.equal(editor.pkg, "example-editor");
      assert.equal(editor.installed, true);
      const wechat = apps.find((app) => app.id === "com.tencent.WeChat.desktop");
      assert.equal(wechat.name, "微信");
      assert.equal(wechat.cat, "网络");
      assert.equal(wechat.app_id, "com.tencent.WeChat");
      assert.equal(wechat.installed, true);
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  },
);

test(
  "r48: Flatpak appstream is read from its hash directory and bundled JSON loads",
  { skip: !pythonReady },
  () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-store-r48-"));
    try {
      const moduleDir = path.join(
        rootDir,
        "overlay/includes.chroot/usr/local/libexec",
      );
      const hashDir = path.join(root, "appstream/flathub/x86_64/0123456789abcdef");
      fs.mkdirSync(hashDir, { recursive: true });
      fs.writeFileSync(
        path.join(hashDir, "appstream.xml.gz"),
        gzipSync(
          Buffer.from(
            `<?xml version="1.0"?><components><component type="desktop-application">
<id>com.tencent.WeChat.desktop</id><name>WeChat</name><name xml:lang="zh_CN">微信</name>
<summary>Chat</summary><summary xml:lang="zh_CN">聊天</summary>
<description><p>Hello <b>world</b></p><ul><li>Item</li></ul></description>
<categories><category>Network</category></categories>
<bundle type="flatpak">app/com.tencent.WeChat/x86_64/stable</bundle>
</component></components>`,
            "utf8",
          ),
        ),
      );
      const catalogPath = path.join(root, "store-catalog.json");
      fs.writeFileSync(
        catalogPath,
        JSON.stringify({
          version: 1,
          counts: { apt: 1, flatpak: 1 },
          apps: [
            {
              id: "org.videolan.VLC.desktop",
              name: "VLC",
              summary: "Player",
              categories: ["AudioVideo"],
              pkgname: "vlc",
              origin: "apt",
              app_id: "org.videolan.VLC",
            },
          ],
        }),
      );
      const code = [
        "import importlib.util, json, sys",
        "from pathlib import Path",
        `sys.path.insert(0, ${JSON.stringify(moduleDir)})`,
        "import ezhou_store_catalog as c",
        `paths = c.flatpak_appstream_paths(Path(${JSON.stringify(path.join(root, "appstream"))}))`,
        "assert len(paths) == 1, paths",
        "items = list(c._iter_components(paths[0], 'flatpak'))",
        "assert len(items) == 1 and items[0].name == '微信', items",
        "assert 'Hello world' in items[0].description and 'Item' in items[0].description, items[0].description",
        `apps = c.load_apps([(paths[0], "flatpak")], {"vlc"}, {"com.tencent.WeChat"}, catalog_path=Path(${JSON.stringify(catalogPath)}))`,
        "names = {a.name: a for a in apps}",
        "assert names['VLC'].origin == 'apt' and names['VLC'].installed is True, names",
        "assert names['微信'].origin == 'flatpak' and names['微信'].installed is True, names",
        "assert names['微信'].category_label() == '网络'",
        "print(json.dumps({'flatpak_paths': len(paths), 'apps': len(apps), 'description': items[0].description}, ensure_ascii=False))",
      ].join("\n");
      const result = spawnSync(python, ["-c", code], {
        encoding: "utf8",
        env: { ...process.env, PYTHONUTF8: "1", PYTHONIOENCODING: "utf-8" },
      });
      assert.equal(result.status, 0, result.stderr);
      const report = JSON.parse(result.stdout.trim().split(/\r?\n/).pop());
      assert.equal(report.flatpak_paths, 1);
      assert.equal(report.apps, 2);
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  },
);

test(
  "r49: WPS-style desktop entries whose Exec points into /opt are matched",
  { skip: !pythonReady },
  () => {
    const code = [
      "import importlib.util, json, sys",
      "from importlib.machinery import SourceFileLoader",
      `loader = SourceFileLoader("ezhou_deb_install", ${JSON.stringify(path.join(rootDir, debInstaller))})`,
      "spec = importlib.util.spec_from_loader('ezhou_deb_install', loader)",
      "m = importlib.util.module_from_spec(spec)",
      "loader.exec_module(m)",
      "fields = m._desktop_entry_fields('[Desktop Entry]\\nType=Application\\nName=WPS Writer\\nName[zh_CN]=WPS 文字\\nExec=/opt/kingsoft/wps-office/office6/wps %F\\nTryExec=/opt/kingsoft/wps-office/office6/wps\\nIcon=wps-office-wps\\n')",
      "owned_paths = {'/opt/kingsoft/wps-office/office6/wps', '/usr/bin/wps', '/usr/share/applications/wps-office-wps.desktop'}",
      "owned_names = {'wps', 'wps-office-wps.desktop'}",
      "assert m._desktop_entry_matches(fields, owned_paths, owned_names) is True",
      "env_fields = m._desktop_entry_fields('[Desktop Entry]\\nType=Application\\nName=WPS\\nExec=env LANG=zh_CN.UTF-8 /opt/kingsoft/wps-office/office6/wps %F\\n')",
      "assert m._desktop_entry_matches(env_fields, owned_paths, owned_names) is True",
      "other = m._desktop_entry_fields('[Desktop Entry]\\nType=Application\\nName=Other\\nExec=/usr/bin/firefox %u\\n')",
      "assert m._desktop_entry_matches(other, owned_paths, owned_names) is False",
      "hidden = m._desktop_entry_fields('[Desktop Entry]\\nType=Application\\nName=WPS\\nExec=/opt/kingsoft/wps-office/office6/wps %F\\nNoDisplay=true\\n')",
      "assert m._desktop_entry_matches(hidden, owned_paths, owned_names) is False",
      "base = m._desktop_entry_fields('[Desktop Entry]\\nType=Application\\nName=WPS uninstaller\\nExec=wps %F\\n')",
      "assert m._desktop_entry_matches(base, owned_paths, owned_names) is True",
      "print(json.dumps({'matched': True, 'tokens': m._desktop_program_tokens(env_fields)}))",
    ].join("\n");
    const result = spawnSync(python, ["-c", code], {
      encoding: "utf8",
      env: { ...process.env, PYTHONUTF8: "1", PYTHONIOENCODING: "utf-8" },
    });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(JSON.parse(result.stdout.trim()).matched, true);
  },
);

test(
  "r49: deb installer creates Desktop icons for package-owned launchers and postinst entries",
  { skip: !pythonReady },
  () => {
    const code = [
      "import importlib.util, json, os, subprocess, sys, tempfile",
      "from importlib.machinery import SourceFileLoader",
      "from pathlib import Path",
      `loader = SourceFileLoader("ezhou_deb_install", ${JSON.stringify(path.join(rootDir, debInstaller))})`,
      "spec = importlib.util.spec_from_loader('ezhou_deb_install', loader)",
      "m = importlib.util.module_from_spec(spec)",
      "loader.exec_module(m)",
      "root = Path(tempfile.mkdtemp(prefix='ezhou-r49-icons-'))",
      "apps = root / 'apps'; apps.mkdir()",
      "desktop = root / 'desktop'",
      "wps = (apps / 'wps-office-wps.desktop')",
      "wps.write_text('[Desktop Entry]\\nType=Application\\nName=WPS Writer\\nName[zh_CN]=WPS 文字\\nExec=/opt/kingsoft/wps-office/office6/wps %F\\nIcon=wps-office-wps\\n', encoding='utf-8')",
      "(apps / 'wps-office-et.desktop').write_text('[Desktop Entry]\\nType=Application\\nName=WPS Spreadsheets\\nExec=/opt/kingsoft/wps-office/office6/et %F\\n', encoding='utf-8')",
      "(apps / 'unrelated.desktop').write_text('[Desktop Entry]\\nType=Application\\nName=Other\\nExec=/usr/bin/other-app %F\\n', encoding='utf-8')",
      "owned = '\\n'.join(['/opt/kingsoft/wps-office/office6/wps', '/opt/kingsoft/wps-office/office6/et', '/usr/bin/wps'])",
      "m.shutil = type('S', (), {'which': staticmethod(lambda name: '/usr/bin/dpkg-query' if name == 'dpkg-query' else None)})",
      "m._desktop_dir = lambda: desktop",
      "m._run = lambda command, **kwargs: subprocess.CompletedProcess(command, 0, owned, '')",
      "os.environ['EZHOU_DESKTOP_ENTRY_ROOTS'] = str(apps)",
      "os.environ.pop('EZHOU_SKIP_DESKTOP_SHORTCUTS', None)",
      "created = m._create_desktop_shortcuts(['wps-office'], root / 'install.log')",
      "names = sorted(p.name for p in desktop.glob('*.desktop'))",
      "assert names == ['wps-office-et.desktop', 'wps-office-wps.desktop'], names",
      "assert (desktop / 'unrelated.desktop').exists() is False",
      "assert len(created) == 2, created",
      "text = (desktop / 'wps-office-wps.desktop').read_text(encoding='utf-8')",
      "assert 'Name[zh_CN]=WPS 文字' in text",
      "print(json.dumps({'created': len(created), 'names': names}))",
    ].join("\n");
    const result = spawnSync(python, ["-c", code], {
      encoding: "utf8",
      env: { ...process.env, PYTHONUTF8: "1", PYTHONIOENCODING: "utf-8" },
    });
    assert.equal(result.status, 0, result.stderr);
    const report = JSON.parse(result.stdout.trim().split(/\r?\n/).pop());
    assert.equal(report.created, 2);
    assert.deepEqual(report.names, [
      "wps-office-et.desktop",
      "wps-office-wps.desktop",
    ]);
  },
);
