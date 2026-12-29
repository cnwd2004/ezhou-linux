import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";
import vm from "node:vm";

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const policy =
  "overlay/includes.chroot/usr/local/share/ezhou/desktop-policy.sh";
const renderer =
  "overlay/includes.chroot/usr/local/libexec/ezhou-render-desktop-config";
const patcher =
  "overlay/includes.chroot/usr/local/libexec/ezhou-patch-plasma-desktop";
const iconAliaser =
  "overlay/includes.chroot/usr/local/libexec/ezhou-fluent-icon-aliases";
const x11SessionFixer =
  "overlay/includes.chroot/usr/local/libexec/ezhou-force-x11-session";
const splashHook = "overlay/hooks/normal/0200-ezhou-splash.hook.binary";
const bash =
  process.platform === "win32"
    ? process.env.EZHOU_BASH || "C:\\Program Files\\Git\\bin\\bash.exe"
    : "bash";
const python =
  process.env.PYTHON || (process.platform === "win32" ? "python" : "python3");

function runShell(script, args = [], env = {}) {
  const shellPath = (value) => {
    const normalized = value.replaceAll("\\", "/");
    if (process.platform !== "win32" || !/^[A-Za-z]:\//.test(normalized)) {
      return normalized;
    }
    const windowsTemp = os.tmpdir().replaceAll("\\", "/");
    if (normalized.startsWith(`${windowsTemp}/`)) {
      return `/tmp/${normalized.slice(windowsTemp.length + 1)}`;
    }
    return `/${normalized[0].toLowerCase()}/${normalized.slice(3)}`;
  };
  const quotedScript = shellPath(script);
  const command = `"$0" "$@"`;
  return spawnSync(
    bash,
    ["-c", command, quotedScript, ...args.map(shellPath)],
    {
      cwd: rootDir,
      encoding: "utf8",
      env: { ...process.env, ...env },
    },
  );
}

function parseConfig(file) {
  const result = new Map();
  let section = "";
  for (const raw of fs.readFileSync(file, "utf8").split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    if (line.startsWith("[") && line.endsWith("]")) {
      section = line.slice(1, -1);
      if (!result.has(section)) result.set(section, new Map());
      continue;
    }
    const at = line.indexOf("=");
    if (at < 0) continue;
    if (!result.has(section)) result.set(section, new Map());
    result.get(section).set(line.slice(0, at), line.slice(at + 1));
  }
  return result;
}

function value(config, section, key) {
  assert.ok(config.has(section), `missing section [${section}]`);
  assert.ok(config.get(section).has(key), `missing key ${key} in [${section}]`);
  return config.get(section).get(key);
}

function pngSize(file) {
  const data = fs.readFileSync(file);
  assert.equal(data.toString("ascii", 1, 4), "PNG", `${file} is not a PNG`);
  return {
    width: data.readUInt32BE(16),
    height: data.readUInt32BE(20),
  };
}

function makeMo(entries) {
  const pairs = entries
    .map(([id, translation]) => [Buffer.from(id, "utf8"), Buffer.from(translation, "utf8")])
    .sort((a, b) => Buffer.compare(a[0], b[0]));
  const count = pairs.length;
  const originalTable = 28;
  const translationTable = originalTable + 8 * count;
  let offset = translationTable + 8 * count;
  const originalIndex = [];
  const translationIndex = [];
  const strings = [];
  for (const [id, translation] of pairs) {
    originalIndex.push([id.length, offset]);
    strings.push(id, Buffer.from([0]));
    offset += id.length + 1;
    translationIndex.push([translation.length, offset]);
    strings.push(translation, Buffer.from([0]));
    offset += translation.length + 1;
  }
  const result = Buffer.alloc(offset);
  result.writeUInt32LE(0x950412de, 0);
  result.writeUInt32LE(0, 4);
  result.writeUInt32LE(count, 8);
  result.writeUInt32LE(originalTable, 12);
  result.writeUInt32LE(translationTable, 16);
  result.writeUInt32LE(0, 20);
  result.writeUInt32LE(0, 24);
  let at = originalTable;
  for (const [length, position] of originalIndex) {
    result.writeUInt32LE(length, at);
    result.writeUInt32LE(position, at + 4);
    at += 8;
  }
  for (const [length, position] of translationIndex) {
    result.writeUInt32LE(length, at);
    result.writeUInt32LE(position, at + 4);
    at += 8;
  }
  Buffer.concat(strings).copy(result, at);
  return result;
}

function render(root) {
  return runShell(renderer, ["--policy", policy, "--root", root]);
}

test("renderer writes one consistent Fluent configuration", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-render-"));
  try {
    const result = render(root);
    assert.equal(result.status, 0, result.stderr);
    const kde = parseConfig(path.join(root, "etc/skel/.config/kdeglobals"));
    assert.equal(value(kde, "General", "ColorScheme"), "FluentLight");
    assert.equal(
      value(kde, "KDE", "LookAndFeelPackage"),
      "org.ezhou.windows11.desktop",
    );
    assert.equal(value(kde, "KDE", "widgetStyle"), "kvantum");
    assert.equal(value(kde, "Icons", "Theme"), "Fluent");

    const plasma = parseConfig(path.join(root, "etc/skel/.config/plasmarc"));
    assert.equal(value(plasma, "Theme", "name"), "Fluent-light");
    for (const kwinPath of [
      "etc/skel/.config/kwinrc",
      "etc/xdg/kwinrc",
    ]) {
      const kwin = parseConfig(path.join(root, kwinPath));
      assert.equal(
        value(kwin, "org.kde.kdecoration2", "library"),
        "org.kde.kwin.aurorae",
      );
      assert.equal(
        value(kwin, "org.kde.kdecoration2", "theme"),
        "Fluent-light",
      );
      assert.equal(
        value(kwin, "org.kde.kdecoration2", "ButtonsOnRight"),
        "IAX",
      );
    }
    const defaults = parseConfig(
      path.join(
        root,
        "usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/defaults",
      ),
    );
    assert.equal(
      value(defaults, "plasmarc][Theme", "name"),
      "Fluent-light",
    );
    assert.equal(
      value(defaults, "kwinrc][org.kde.kdecoration2", "library"),
      "org.kde.kwin.aurorae",
    );
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("renderer applies the Inter typography stack to KDE and GTK defaults", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-fonts-"));
  try {
    const result = render(root);
    assert.equal(result.status, 0, result.stderr);
    const font = "Inter,10,-1,5,50,0,0,0,0,0";
    const smallFont = "Inter,8,-1,5,50,0,0,0,0,0";
    const kde = parseConfig(path.join(root, "etc/skel/.config/kdeglobals"));
    for (const key of ["font", "menuFont", "toolBarFont"]) {
      assert.equal(value(kde, "General", key), font, key);
    }
    assert.equal(value(kde, "General", "smallestReadableFont"), smallFont);
    assert.equal(value(kde, "WM", "activeFont"), font);
    assert.equal(value(kde, "WM", "inactiveFont"), font);

    const defaults = parseConfig(
      path.join(
        root,
        "usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/defaults",
      ),
    );
    assert.equal(value(defaults, "kdeglobals][General", "font"), font);
    assert.equal(value(defaults, "kdeglobals][General", "menuFont"), font);
    assert.equal(value(defaults, "kdeglobals][General", "toolBarFont"), font);
    assert.equal(value(defaults, "kdeglobals][WM", "activeFont"), font);
    assert.equal(value(defaults, "kdeglobals][WM", "inactiveFont"), font);

    for (const version of ["3.0", "4.0"]) {
      const gtk = parseConfig(
        path.join(root, `etc/skel/.config/gtk-${version}/settings.ini`),
      );
      assert.equal(value(gtk, "Settings", "gtk-theme-name"), "Fluent-Light");
      assert.equal(value(gtk, "Settings", "gtk-icon-theme-name"), "Fluent");
      assert.equal(value(gtk, "Settings", "gtk-font-name"), "Inter 10");
      assert.equal(
        value(gtk, "Settings", "gtk-application-prefer-dark-theme"),
        "0",
      );
    }
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("Fluent Plasma theme ships Plasma 6 JSON metadata", () => {
  const themeDir = path.join(
    rootDir,
    "overlay/includes.chroot/usr/share/plasma/desktoptheme/Fluent-light",
  );
  const metadata = JSON.parse(
    fs.readFileSync(path.join(themeDir, "metadata.json"), "utf8"),
  );
  assert.equal(metadata.KPlugin.Id, "Fluent-light");
  assert.equal(metadata.KPlugin.Name, "Fluent Light");
  assert.equal(metadata["X-Plasma-API"], "5.0");
  assert.equal(fs.existsSync(path.join(themeDir, "metadata.desktop")), false);
});

test("Fluent icon theme has KDE-compatible metadata and installed directories", () => {
  const themeDir = path.join(
    rootDir,
    "overlay/includes.chroot/usr/share/icons/Fluent",
  );
  const indexPath = path.join(themeDir, "index.theme");
  const bytes = fs.readFileSync(indexPath);
  assert.notDeepEqual(
    [...bytes.subarray(0, 3)],
    [0xef, 0xbb, 0xbf],
    "KConfig rejects a UTF-8 BOM before [Icon Theme]",
  );

  const lines = bytes.toString("utf8").split(/\r?\n/);
  const entries = new Map();
  let section = "";
  for (const [index, raw] of lines.entries()) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    if (line.startsWith("[") && line.endsWith("]")) {
      section = line.slice(1, -1);
      continue;
    }
    const separator = line.indexOf("=");
    assert.ok(
      separator > 0,
      `invalid index.theme line ${index + 1}: ${JSON.stringify(line)}`,
    );
    if (!entries.has(section)) entries.set(section, new Map());
    entries.get(section).set(line.slice(0, separator), line.slice(separator + 1));
  }
  assert.ok(entries.has("Icon Theme"), "missing [Icon Theme] section");
  const rootEntries = entries.get("Icon Theme");
  assert.equal(rootEntries.get("Name"), "Fluent");
  assert.equal(rootEntries.get("Inherits"), "hicolor");
  const directories = (rootEntries.get("Directories") || "")
    .split(",")
    .filter(Boolean);
  assert.ok(directories.length >= 30, "icon theme directory list is incomplete");
  const validContexts = new Set([
    "Actions",
    "Animations",
    "Applications",
    "Categories",
    "Devices",
    "Emblems",
    "Emotes",
    "FileSystems",
    "International",
    "MimeTypes",
    "Places",
    "Status",
  ]);
  for (const directory of directories) {
    assert.ok(
      fs.statSync(path.join(themeDir, directory)).isDirectory(),
      `declared icon directory is missing: ${directory}`,
    );
    const sectionValues = entries.get(directory);
    assert.ok(sectionValues, `missing metadata section [${directory}]`);
    assert.match(sectionValues.get("Size") || "", /^[1-9]\d*$/);
    const type = sectionValues.get("Type");
    assert.ok(["Fixed", "Scalable", "Threshold"].includes(type));
    assert.ok(
      validContexts.has(sectionValues.get("Context")),
      `invalid freedesktop context in [${directory}]`,
    );
    if (type === "Scalable") {
      assert.match(sectionValues.get("MinSize") || "", /^\d+$/);
      assert.match(sectionValues.get("MaxSize") || "", /^\d+$/);
      assert.ok(
        Number(sectionValues.get("MinSize")) <= Number(sectionValues.get("Size")),
        `MinSize exceeds Size in [${directory}]`,
      );
      assert.ok(
        Number(sectionValues.get("Size")) <= Number(sectionValues.get("MaxSize")),
        `MaxSize is below Size in [${directory}]`,
      );
    }
  }
});

test("Fluent icon aliases cover installed KDE applications without Breeze fallback", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-icons-"));
  try {
    const apps = path.join(root, "scalable/apps");
    fs.mkdirSync(apps, { recursive: true });
    const baseIcons = [
      "file-manager",
      "terminal",
      "accessories-screenshot",
      "flatpak-discover",
      "calc",
      "preferences-kde-connect",
      "kate",
      "ark",
      "gwenview",
      "okular",
      "kwrite",
      "elisa",
      "keyring-manager",
      "systemsettings",
      "chromium",
    ];
    const sourceApps = path.join(
      rootDir,
      "overlay/includes.chroot/usr/share/icons/Fluent/scalable/apps",
    );
    for (const icon of baseIcons) {
      assert.ok(
        fs.existsSync(path.join(sourceApps, `${icon}.svg`)),
        `vendored Fluent icon source is missing: ${icon}.svg`,
      );
    }
    for (const icon of baseIcons) {
      fs.writeFileSync(path.join(apps, `${icon}.svg`), `<svg>${icon}</svg>`);
    }
    const expected = new Map([
      ["system-file-manager", "file-manager"],
      ["org.kde.dolphin", "file-manager"],
      ["utilities-terminal", "terminal"],
      ["konsole", "terminal"],
      ["org.kde.konsole", "terminal"],
      ["spectacle", "accessories-screenshot"],
      ["org.kde.spectacle", "accessories-screenshot"],
      ["plasma-discover", "flatpak-discover"],
      ["org.kde.discover", "flatpak-discover"],
      ["kcalc", "calc"],
      ["kdeconnect", "preferences-kde-connect"],
      ["org.kde.kdeconnect", "preferences-kde-connect"],
      ["org.kde.kate", "kate"],
      ["org.kde.ark", "ark"],
      ["org.kde.gwenview", "gwenview"],
      ["org.kde.okular", "okular"],
      ["org.kde.kwrite", "kwrite"],
      ["org.kde.elisa", "elisa"],
      ["org.kde.kwalletmanager5", "keyring-manager"],
      ["org.kde.systemsettings", "systemsettings"],
      ["chromium-browser", "chromium"],
    ]);

    let result = runShell(iconAliaser, ["--root", root]);
    assert.equal(result.status, 0, result.stderr);
    for (const [alias, target] of expected) {
      assert.equal(
        fs.readFileSync(path.join(apps, `${alias}.svg`), "utf8"),
        `<svg>${target}</svg>`,
        `${alias}.svg must resolve to the Fluent ${target} artwork`,
      );
    }

    // Re-running the hook must converge to the same content.
    result = runShell(iconAliaser, ["--root", root]);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(
      fs.readFileSync(path.join(apps, "plasma-discover.svg"), "utf8"),
      "<svg>flatpak-discover</svg>",
    );

    const broken = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-icons-broken-"));
    try {
      fs.mkdirSync(path.join(broken, "scalable/apps"), { recursive: true });
      result = runShell(iconAliaser, ["--root", broken]);
      assert.notEqual(result.status, 0);
      assert.match(result.stderr, /missing Fluent icon source/);
      assert.equal(
        fs.existsSync(path.join(broken, "scalable/apps/system-file-manager.svg")),
        false,
        "a broken icon source must fail before creating aliases",
      );
    } finally {
      fs.rmSync(broken, { recursive: true, force: true });
    }
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("live boot forces the real X11 session instead of live-config's Wayland name", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-x11-"));
  try {
    const liveConfig = path.join(root, "lib/live/config");
    const waylandSystem = path.join(root, "usr/share/wayland-sessions");
    const waylandLocal = path.join(root, "usr/local/share/wayland-sessions");
    const sddmState = path.join(root, "var/lib/sddm");
    const etc = path.join(root, "etc");
    for (const directory of [liveConfig, waylandSystem, waylandLocal, sddmState, etc]) {
      fs.mkdirSync(directory, { recursive: true });
    }
    fs.writeFileSync(
      path.join(liveConfig, "0085-sddm"),
      `# stock Debian live-config
case "\${LIVE_X_SESSION_MANAGER}" in
    /usr/bin/startplasma-x11)
        LIVE_SESSION="plasma.desktop"
        ;;
    /usr/bin/startlxqt)
        LIVE_SESSION="lxqt.desktop"
        ;;
esac
`,
    );
    fs.writeFileSync(
      path.join(waylandSystem, "plasma.desktop"),
      "[Desktop Entry]\nExec=/usr/bin/startplasma-wayland\n",
    );
    fs.writeFileSync(
      path.join(waylandLocal, "plasma.desktop"),
      "[Desktop Entry]\nExec=/usr/bin/startplasma-wayland\n",
    );
    fs.writeFileSync(
      path.join(sddmState, "state.conf"),
      "[Last]\nSession=/usr/share/wayland-sessions/plasma.desktop\n",
    );
    fs.writeFileSync(
      path.join(etc, "sddm.conf"),
      "[Autologin]\nUser=user\nSession=plasma.desktop\n",
    );

    let result = runShell(x11SessionFixer, [root]);
    assert.equal(result.status, 0, result.stderr);
    const patchedLiveConfig = fs.readFileSync(
      path.join(liveConfig, "0085-sddm"),
      "utf8",
    );
    assert.match(
      patchedLiveConfig,
      /\/usr\/bin\/startplasma-x11\)\s+LIVE_SESSION="plasmax11\.desktop"/,
    );
    assert.match(
      patchedLiveConfig,
      /\/usr\/bin\/startlxqt\)\s+LIVE_SESSION="lxqt\.desktop"/,
      "unrelated live-config branches must remain untouched",
    );
    assert.equal(
      fs.existsSync(path.join(waylandSystem, "plasma.desktop")),
      false,
    );
    assert.equal(
      fs.existsSync(path.join(waylandSystem, "plasma.desktop.disabled")),
      true,
    );
    assert.equal(
      fs.existsSync(path.join(waylandLocal, "plasma.desktop")),
      false,
    );
    assert.equal(fs.existsSync(path.join(sddmState, "state.conf")), false);
    const sddm = parseConfig(path.join(etc, "sddm.conf"));
    assert.equal(value(sddm, "Autologin", "User"), "user");
    assert.equal(value(sddm, "Autologin", "Session"), "plasmax11.desktop");

    const snapshot = [
      patchedLiveConfig,
      fs.readFileSync(path.join(etc, "sddm.conf"), "utf8"),
    ];
    result = runShell(x11SessionFixer, [root]);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(
      [
        fs.readFileSync(path.join(liveConfig, "0085-sddm"), "utf8"),
        fs.readFileSync(path.join(etc, "sddm.conf"), "utf8"),
      ],
      snapshot,
      "the fixer must be idempotent",
    );

    const unsupported = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-x11-bad-"));
    try {
      fs.mkdirSync(path.join(unsupported, "lib/live/config"), {
        recursive: true,
      });
      fs.writeFileSync(
        path.join(unsupported, "lib/live/config/0085-sddm"),
        "#!/bin/sh\n# upstream script changed\n",
      );
      result = runShell(x11SessionFixer, [unsupported]);
      assert.notEqual(result.status, 0);
      assert.match(result.stderr, /cannot locate the Plasma X11 live-config branch/);
    } finally {
      fs.rmSync(unsupported, { recursive: true, force: true });
    }
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("Plasma pre-layout configures native menu before containments load", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-menu-"));
  try {
    const result = render(root);
    assert.equal(result.status, 0, result.stderr);
    const prelayoutPath = path.join(
      root,
      "usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/layouts/org.kde.plasma.desktop-prelayout.js",
    );
    assert.ok(fs.existsSync(prelayoutPath));
    const values = new Map();
    function ConfigFile(parent, group) {
      const prefix = typeof parent === "string" ? parent : parent.prefix;
      const prefixWithGroup = `${prefix}][${group}`;
      return {
        prefix: prefixWithGroup,
        writeEntry(key, entryValue) {
          values.set(`${prefixWithGroup}][${key}`, entryValue);
        },
      };
    }
    vm.runInNewContext(fs.readFileSync(prelayoutPath, "utf8"), {
      ConfigFile,
    });
    const section =
      "plasma-org.kde.plasma.desktop-appletsrc][ActionPlugins][0][RightButton;NoModifier";
    assert.equal(values.get(`${section}][_context`), "true");
    assert.equal(values.get(`${section}][_wallpaper`), "false");
    for (const key of [
      "configure",
      "_display_settings",
      "add widgets",
      "_add panel",
      "manage activities",
      "edit mode",
      "remove",
    ]) {
      assert.equal(values.get(`${section}][${key}`), "false", key);
    }
    const panelMenuSection =
      "plasma-org.kde.plasma.desktop-appletsrc][ActionPlugins][1][RightButton;NoModifier";
    assert.equal(
      values.get(
        "plasma-org.kde.plasma.desktop-appletsrc][ActionPlugins][1][RightButton;NoModifier",
      ),
      "org.kde.contextmenu",
    );
    assert.equal(values.get(`${panelMenuSection}][_context`), "true");
    for (const key of ["add widgets", "configure", "remove"]) {
      assert.equal(values.get(`${panelMenuSection}][${key}`), "false", key);
    }
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("first-login defaults apply once and do not stamp a failed run", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-first-"));
  try {
    const rendered = render(root);
    assert.equal(rendered.status, 0, rendered.stderr);
    const helper = path.join(root, "usr/local/bin/ezhou-kde-defaults");
    const fakeBin = path.join(root, "fake-bin");
    const calls = path.join(root, "calls.log");
    fs.mkdirSync(fakeBin);
    for (const command of [
      "plasma-apply-lookandfeel",
      "plasma-apply-wallpaperimage",
      "plasma-apply-desktoptheme",
      "plasma-apply-colorscheme",
      "qdbus",
    ]) {
      const file = path.join(fakeBin, command);
      fs.writeFileSync(
        file,
        `#!/bin/sh\nprintf '%s\\n' '${command}' "\$*" >> "\${FAKE_CALLS}"\nexit "\${FAKE_EXIT:-0}"\n`,
      );
      fs.chmodSync(file, 0o755);
    }
    const home = path.join(root, "home");
    const toPosix = (p) => {
      if (process.platform !== "win32") return p;
      return spawnSync(bash, ["-c", 'cygpath -u "$1"', "_", p], {
        encoding: "utf8",
      }).stdout.trim();
    };
    const env = {
      HOME: toPosix(home),
      PATH: `${toPosix(fakeBin)}:/usr/bin:/bin`,
      FAKE_CALLS: toPosix(calls),
    };
    let result = runShell(helper, [], env);
    assert.equal(result.status, 0, result.stderr);
    const applied = fs.readFileSync(calls, "utf8");
    assert.match(applied, /plasma-apply-lookandfeel/);
    assert.match(applied, /--apply/);
    assert.match(applied, /org\.ezhou\.windows11\.desktop/);
    assert.match(
      applied,
      /qdbus6?\s+org\.kde\.plasmashell \/PlasmaShell org\.kde\.PlasmaShell\.evaluateScript/,
      "existing profiles must be migrated to a fixed panel at login",
    );
    assert.match(applied, /p\.floating = false/);
    assert.match(applied, /p\.lengthMode = "fill"/);
    assert.ok(
      fs.existsSync(path.join(home, ".config/ezhou-theme-v9")),
      "successful run must create completion stamp",
    );

    fs.writeFileSync(calls, "");
    result = runShell(helper, [], env);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.readFileSync(calls, "utf8"), "");

    const failedHome = path.join(root, "failed-home");
    result = runShell(helper, [], {
      ...env,
      HOME: toPosix(failedHome),
      FAKE_EXIT: "1",
    });
    assert.notEqual(result.status, 0);
    assert.equal(
      fs.existsSync(path.join(failedHome, ".config/ezhou-theme-v9")),
      false,
    );
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("Plasma 6 patch replaces stock shared actions with ordered custom actions", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-patch-"));
  try {
    const ui = path.join(
      root,
      "usr/share/plasma/plasmoids/org.kde.desktopcontainment/contents/ui",
    );
    fs.mkdirSync(ui, { recursive: true });
    const layer = path.join(ui, "FolderViewLayer.qml");
    const main = path.join(ui, "main.qml");
    const folderview = path.join(ui, "FolderView.qml");
    const kickoffUi = path.join(
      root,
      "usr/share/plasma/plasmoids/org.kde.plasma.kickoff/contents/ui",
    );
    fs.mkdirSync(kickoffUi, { recursive: true });
    const kickoff = path.join(kickoffUi, "main.qml");
    const taskmanagerUi = path.join(
      root,
      "usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui",
    );
    fs.mkdirSync(taskmanagerUi, { recursive: true });
    const taskmanager = path.join(taskmanagerUi, "main.qml");
    const showdesktopUi = path.join(
      root,
      "usr/share/plasma/plasmoids/org.kde.plasma.showdesktop/contents/ui",
    );
    fs.mkdirSync(showdesktopUi, { recursive: true });
    const showdesktop = path.join(showdesktopUi, "main.qml");
    fs.writeFileSync(
      kickoff,
      `import QtQuick\nimport org.kde.plasma.plasmoid\nimport org.kde.plasma.core as PlasmaCore\n\nPlasmoidItem {\n    Image {\n        source: Plasmoid.icon\n    }\n    Plasmoid.contextualActions: [\n        PlasmaCore.Action {\n            text: i18n("Edit Applications…")\n            icon.name: "kmenuedit"\n            visible: Plasmoid.immutability !== PlasmaCore.Types.SystemImmutable\n            onTriggered: processRunner.runMenuEditor()\n        }\n    ]\n    Component.onCompleted: {\n        if (Plasmoid.hasOwnProperty("activationTogglesExpanded")) {\n            Plasmoid.activationTogglesExpanded = true\n        }\n    }\n}\n`,
    );
    fs.writeFileSync(
      layer,
      `FocusScope {\n    property var sharedActions: ["newMenu", "paste", "undo", "emptyTrash"]\n    Component.onCompleted: {\n        Plasmoid.contextualActions.push(actionSeparator);\n    }\n}\n`,
    );
    fs.writeFileSync(
      main,
      `import QtQuick 2.15\nimport org.kde.plasma.core as PlasmaCore\n\nContainmentItem {\n    id: root\n}\n`,
    );
    fs.writeFileSync(
      folderview,
      `FocusScope {\n    id: main\n    property alias sortMode: dir.sortMode\n    function positionViewAtBeginning() {\n        gridView.positionViewAtBeginning();\n    }\n    function onMove(x, y) {\n        if (moves.length) {\n            gridView.currentIndex = positioner.move(moves);\n            gridView.forceLayout();\n        }\n    }\n}\n`,
    );
    fs.writeFileSync(
      taskmanager,
      `import QtQuick\nimport org.kde.plasma.plasmoid\nimport org.kde.plasma.core as PlasmaCore\n\nPlasmoidItem {\n    id: tasks\n}\n`,
    );
    fs.writeFileSync(
      showdesktop,
      `import QtQuick\nimport org.kde.plasma.plasmoid\n\nPlasmoidItem {\n    id: root\n    toolTipSubText: activeController.description\n    Plasmoid.title: activeController.title\n    Plasmoid.icon: Plasmoid.configuration.icon\n}\n`,
    );
    let result = runShell(patcher, [root]);
    assert.equal(result.status, 0, result.stderr);
    assert.match(
      fs.readFileSync(layer, "utf8"),
      /property var sharedActions: \[\]/,
    );
    const patched = fs.readFileSync(main, "utf8");
    assert.match(patched, /import org\.kde\.plasma\.plasma5support as P5Support/);
    let previous = -1;
    for (const action of [
      "刷新桌面",
      "新建文件夹",
      "自动对齐图标",
      "打开终端",
      "显示设置",
      "应用中心",
      "系统设置",
      "关于鄂州品牌网",
    ]) {
      const at = patched.indexOf(`text: i18n("${action}")`);
      assert.ok(at > previous, `${action} out of order`);
      previous = at;
    }
    assert.match(patched, /P5Support\.DataSource/);
    assert.match(patched, /Plasmoid\.contextualActions: \[/);
    assert.match(patched, /folderViewLayer\.view\.ezhouAlignIconsToGrid\(\)/);
    const patchedFolderView = fs.readFileSync(folderview, "utf8");
    assert.match(patchedFolderView, /ezhou-align-icons-v1/);
    assert.match(patchedFolderView, /function ezhouAlignIconsToGrid\(\)/);
    assert.match(patchedFolderView, /positioner\.reset\(\);/);
    assert.match(patchedFolderView, /Plasmoid\.isContainment/);
    assert.match(patchedFolderView, /function ezhouRestoreSystemIconPriority\(\)/);
    assert.match(patchedFolderView, /property var ezhouSystemIconUrls: \[/);
    assert.match(patchedFolderView, /"desktop:\/my-computer\.desktop",/);
    assert.match(patchedFolderView, /"desktop:\/trash\.desktop",/);
    assert.match(patchedFolderView, /positioner\.indexForUrl\(ezhouSystemIconUrls\[u\]\)/);
    assert.match(patchedFolderView, /positioner\.move\(\[from, gridView\.count\]\)/);
    assert.match(
      patchedFolderView,
      /gridView\.currentIndex = positioner\.move\(moves\);\n            gridView\.forceLayout\(\);\n                ezhouRestoreSystemIconPriority\(\);/,
      "a drag must restore the system-icon priority",
    );
    const patchedTaskManager = fs.readFileSync(taskmanager, "utf8");
    assert.match(
      patchedTaskManager,
      /import org\.kde\.plasma\.plasma5support as P5Support/,
    );
    assert.match(patchedTaskManager, /Plasmoid\.contextualActions: \[/);
    assert.match(patchedTaskManager, /plasma-systemmonitor/);
    assert.match(patchedTaskManager, /ezhou-taskmanager-only-menu-v1/);
    assert.match(patchedTaskManager, /ezhouTaskbarMenuAnchorOne/);
    assert.match(patchedTaskManager, /ezhouTaskbarMenuAnchorTwo/);
    assert.match(patchedTaskManager, /id: ezhouContainmentTaskManagerAction/);
    assert.match(patchedTaskManager, /containment\.contextualActions = \[/);
    assert.match(
      patchedTaskManager,
      /containment\.contextualActions = \[\s*ezhouContainmentTaskManagerAction,/,
      "the panel containment menu itself must expose Task Manager",
    );
    assert.match(patchedTaskManager, /Plasmoid\.internalAction\("configure"\)/);
    assert.match(patchedTaskManager, /configureAction\.enabled = false/);
    assert.match(patchedTaskManager, /Plasmoid\.internalAction\("alternatives"\)/);
    assert.match(patchedTaskManager, /onInternalActionsChanged/);
    assert.match(patchedTaskManager, /任务管理器/);
    assert.match(
      fs.readFileSync(kickoff, "utf8"),
      /Plasmoid\.icon\.startsWith\("file:\/"\) \? Plasmoid\.icon : ""/,
    );
    const patchedKickoff = fs.readFileSync(kickoff, "utf8");
    assert.match(patchedKickoff, /ezhou-kickoff-menu-v1/);
    assert.match(patchedKickoff, /ezhouStartPositionDataSource/);
    assert.match(patchedKickoff, /设置开始图标的方向/);
    assert.match(patchedKickoff, /ezhouHideInternalMenuItem\("configure"\)/);
    assert.match(patchedKickoff, /ezhouHideInternalMenuItem\("remove"\)/);
    assert.doesNotMatch(patchedKickoff, /Edit Applications/);
    const patchedShowDesktop = fs.readFileSync(showdesktop, "utf8");
    assert.match(patchedShowDesktop, /ezhou-showdesktop-icon-only-v1/);
    assert.match(patchedShowDesktop, /toolTipMainText: ""/);
    assert.match(patchedShowDesktop, /toolTipSubText: ""/);
    assert.match(patchedShowDesktop, /Plasmoid\.title: ""/);
    assert.doesNotMatch(patchedShowDesktop, /toolTipSubText: activeController\.description/);
    assert.doesNotMatch(patchedShowDesktop, /Plasmoid\.title: activeController\.title/);

    const snapshot = [
      fs.readFileSync(layer, "utf8"),
      patched,
      patchedFolderView,
      patchedShowDesktop,
      fs.readFileSync(kickoff, "utf8"),
      patchedTaskManager,
    ];
    result = runShell(patcher, [root]);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(
      [
        fs.readFileSync(layer, "utf8"),
        fs.readFileSync(main, "utf8"),
        fs.readFileSync(folderview, "utf8"),
        fs.readFileSync(showdesktop, "utf8"),
        fs.readFileSync(kickoff, "utf8"),
        fs.readFileSync(taskmanager, "utf8"),
      ],
      snapshot,
    );

    fs.writeFileSync(layer, "FocusScope {}\n");
    result = runShell(patcher, [root]);
    assert.notEqual(result.status, 0);
    assert.equal(fs.readFileSync(layer, "utf8"), "FocusScope {}\n");
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("Windows shortcut generation escapes Desktop Entry arguments", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-shortcuts-"));
  try {
    const bottle = path.join(root, "bottle");
    const programs = path.join(
      bottle,
      "drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs",
    );
    const desktop = path.join(root, "Desktop");
    fs.mkdirSync(programs, { recursive: true });
    fs.mkdirSync(desktop);
    const app = path.join(programs, "100% Tools.exe");
    fs.writeFileSync(app, "");
    const toPosix = (p) => {
      if (process.platform !== "win32") return p;
      return spawnSync(bash, ["-c", 'cygpath -u "$1"', "_", p], {
        encoding: "utf8",
      }).stdout.trim();
    };
    const result = runShell(
      "overlay/includes.chroot/usr/local/bin/ezhou-windows-shortcuts",
      [],
      {
        BOTTLE_PATH: toPosix(bottle),
        BOTTLE_NAME: 'Test "Bottle" 100%',
        DESKTOP_DIR: toPosix(desktop),
      },
    );
    assert.equal(result.status, 0, result.stderr);
    const generated = fs
      .readdirSync(desktop)
      .find((name) => name.startsWith("100%"));
    assert.ok(generated);
    const entry = fs.readFileSync(path.join(desktop, generated), "utf8");
    assert.match(entry, /Test \\"Bottle\\" 100%%/);
    assert.match(entry, /100%% Tools\.exe/);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("build refuses an unversioned stale source copy", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-build-guard-"));
  try {
    const copied = path.join(root, "build.sh");
    fs.copyFileSync(path.join(rootDir, "build.sh"), copied);
    fs.chmodSync(copied, 0o755);
    fs.mkdirSync(path.join(root, ".repo"));
    fs.writeFileSync(path.join(root, ".repo/build.sh"), "#!/bin/sh\n");
    fs.chmodSync(path.join(root, ".repo/build.sh"), 0o755);
    const result = runShell(copied);
    assert.equal(result.status, 78);
    assert.match(result.stderr, /not a Git worktree/i);
    assert.match(result.stderr, /\.repo/);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("live bootloaders disable the redundant boot-time ldconfig rebuild", () => {
  const configure = fs.readFileSync(path.join(rootDir, "configure.sh"), "utf8");
  assert.match(
    configure,
    /--bootappend-live "[^"]*systemd\.mask=ldconfig\.service/,
    "the live-build default kernel command line must mask ldconfig.service",
  );
  assert.match(
    configure,
    /--bootappend-live "[^"]*timezone=Asia\/Shanghai/,
    "live-config must not reset the live session to UTC",
  );
  const brandHook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0100-ezhou-brand.hook.chroot"),
    "utf8",
  );
  assert.match(
    brandHook,
    /'GRUB_TIMEOUT=3'/,
    "r53: installed systems boot automatically after a short hidden timeout",
  );
  assert.match(
    brandHook,
    /'GRUB_TIMEOUT_STYLE=hidden'/,
    "r53: the installed GRUB menu must be hidden by default; Esc still reveals it for Windows",
  );
  assert.match(
    brandHook,
    /'GRUB_DEFAULT=0'/,
    "r53: the default GRUB entry must be Ezhou Linux, not the Advanced submenu",
  );
  assert.match(
    brandHook,
    /'GRUB_DISABLE_RECOVERY=true'/,
    "r53: do not show recovery-mode entries in the installed GRUB menu",
  );
  assert.match(
    brandHook,
    /'GRUB_DISABLE_OS_PROBER=false'/,
    "r52: os-prober must be enabled so GRUB finds an existing Windows installation",
  );
  assert.doesNotMatch(
    brandHook,
    /'GRUB_TIMEOUT=0'|'GRUB_TIMEOUT_STYLE=menu'/,
    "r53: the installed GRUB must neither wait forever nor show a visible menu by default",
  );
  assert.match(
    brandHook,
    /rm -f \/etc\/grub\.d\/30_uefi-firmware/,
    "r53: remove the English UEFI Firmware Settings GRUB menu entry",
  );
  assert.match(
    brandHook,
    /if \[ ! -f \/etc\/default\/grub \]; then/,
    "r45: the live rootfs must create /etc/default/grub even though live-build purges GRUB packages",
  );

  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-boot-"));
  try {
    const isolinux = path.join(root, "isolinux");
    const grub = path.join(root, "boot/grub");
    fs.mkdirSync(isolinux, { recursive: true });
    fs.mkdirSync(grub, { recursive: true });
    fs.writeFileSync(path.join(isolinux, "isolinux.cfg"), "timeout 0\n");
    fs.writeFileSync(
      path.join(isolinux, "live.cfg"),
      "label live\n    menu label Live\n    kernel /live/vmlinuz\n    append boot=live quiet splash loglevel=3 vt.global_cursor_default=0\n",
    );
    fs.writeFileSync(
      path.join(grub, "grub.cfg"),
      'set timeout=0\nmenuentry "Live" {\n  linux /live/vmlinuz boot=live quiet splash loglevel=3 vt.global_cursor_default=0\n}\n',
    );

    let result = runShell(splashHook, [root]);
    assert.equal(result.status, 0, result.stderr);
    const liveCfg = fs.readFileSync(path.join(isolinux, "live.cfg"), "utf8");
    const grubCfg = fs.readFileSync(path.join(root, "boot/grub/grub.cfg"), "utf8");
    assert.match(
      fs.readFileSync(path.join(isolinux, "isolinux.cfg"), "utf8"),
      /^timeout 1$/m,
      "r45: the BIOS menu must time out after 0.1 s instead of pausing",
    );
    assert.match(
      grubCfg,
      /^set timeout=0$/m,
      "r45: GRUB must boot the default entry without a visible delay",
    );
    assert.match(liveCfg, /^\s*append .*systemd\.mask=ldconfig\.service/m);
    assert.match(grubCfg, /^\s*linux .*systemd\.mask=ldconfig\.service/m);
    assert.match(liveCfg, /^\s*append .*timezone=Asia\/Shanghai/m);
    assert.match(grubCfg, /^\s*linux .*timezone=Asia\/Shanghai/m);
    assert.match(liveCfg, /quiet splash loglevel=3 vt\.global_cursor_default=0/);
    assert.equal(
      (liveCfg.match(/systemd\.mask=ldconfig\.service/g) || []).length,
      1,
    );
    assert.equal(
      (grubCfg.match(/systemd\.mask=ldconfig\.service/g) || []).length,
      1,
    );

    result = runShell(splashHook, [root]);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(
      (
        fs
          .readFileSync(path.join(isolinux, "live.cfg"), "utf8")
          .match(/systemd\.mask=ldconfig\.service/g) || []
      ).length,
      1,
      "binary hook must be idempotent",
    );
    assert.match(
      fs.readFileSync(path.join(root, "boot/grub/grub.cfg"), "utf8"),
      /^set timeout=0$/m,
      "the GRUB timeout must stay at zero on a second hook run",
    );
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("push never creates a replacement Git history", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-push-guard-"));
  try {
    const copied = path.join(root, "push.sh");
    fs.copyFileSync(path.join(rootDir, "push.sh"), copied);
    fs.chmodSync(copied, 0o755);
    const result = runShell(copied, ["https://example.invalid/repo.git"]);
    assert.equal(result.status, 78);
    assert.match(result.stderr, /existing Git worktree/i);
    assert.equal(fs.existsSync(path.join(root, ".git")), false);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("push publishes release tags so the tag-triggered ISO build runs", () => {
  const script = fs.readFileSync(path.join(rootDir, "push.sh"), "utf8");
  assert.match(
    script,
    /git tag --points-at HEAD --list 'v\*'/,
    "push.sh must select only release tags that point at the commit being pushed",
  );
  assert.match(script, /git push -u origin HEAD/);
  assert.match(script, /git push origin "\$\{RELEASE_TAGS\[@\]\}"/);
  assert.doesNotMatch(
    script,
    /--follow-tags/,
    "push.sh must not publish unrelated historical annotated tags",
  );
});

test("first-login layout keeps a full-width panel and right-side clock", () => {
  const calls = [];
  const added = [];
  const removed = [];
  const writes = new Map();
  const makeWidget = (type) => ({
    type,
    currentConfigGroup: [],
    writeConfig(key, value) {
      writes.set(`${type}:${key}`, value);
    },
    readConfig(key, fallback) {
      return fallback;
    },
    remove() {
      removed.push(type);
    },
  });
  const icontasks = makeWidget("org.kde.plasma.icontasks");
  const unwanted = [
    makeWidget("org.kde.plasma.pager"),
    makeWidget("org.kde.plasma.kimpanel"),
    makeWidget("org.kde.plasma.showdesktop"),
  ];
  const clock = makeWidget("org.kde.plasma.digitalclock");
  const launcher = makeWidget("org.kde.plasma.kickoff");
  const tray = {
    ...makeWidget("org.kde.plasma.systemtray"),
    readConfig(key, fallback) {
      return key === "SystrayContainmentId" ? 42 : fallback;
    },
  };
  const showDesktop = makeWidget("org.kde.plasma.minimizeall");
  const panel = {
    screen: 0,
    addWidget(type) {
      added.push(type);
    },
    widgets(type) {
      if (type === "org.kde.plasma.icontasks") return [icontasks];
      if (type === "org.kde.plasma.pager") return [unwanted[0]];
      if (type === "org.kde.plasma.kimpanel") return [unwanted[1]];
      if (type === "org.kde.plasma.showdesktop") return [unwanted[2]];
      if (type === "org.kde.plasma.digitalclock") return [clock];
      if (type === "org.kde.plasma.kickoff") return [launcher];
      if (type === "org.kde.plasma.systemtray") return [tray];
      if (type === "org.kde.plasma.minimizeall") return [showDesktop];
      return [];
    },
  };
  const trayInitial = {
    hiddenItems: "org.kde.plasma.devicenotifier,Fcitx",
    shownItems: "org.kde.plasma.clipboard",
    disabledStatusNotifiers: "Fcitx,example-notifier",
  };
  const trayContainment = {
    ...makeWidget("tray"),
    readConfig(key, fallback) {
      return Object.hasOwn(trayInitial, key) ? trayInitial[key] : fallback;
    },
  };
  const desktop = makeWidget("desktop");
  desktop.screen = 0;
  desktop.wallpaperPlugin = "";
  const context = {
    gridUnit: 10,
    JSON,
    Math,
    Panel: function Panel() {
      return panel;
    },
    loadTemplate(name) {
      calls.push(["template", name]);
    },
    panels() {
      return [panel];
    },
    screenGeometry() {
      return { width: 1920, height: 1080 };
    },
    desktopById() {
      return trayContainment;
    },
    desktopsForActivity() {
      return [desktop];
    },
    currentActivity() {
      return "activity";
    },
  };
  const source = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/share/ezhou/plasma/org.kde.plasma.desktop-layout.js",
    ),
    "utf8",
  );
  vm.runInNewContext(source, context);

  assert.equal(
    panel.floating,
    false,
    "the taskbar must stay docked instead of jumping between floating and edge states",
  );
  assert.equal(
    panel.lengthMode,
    "fill",
    "Plasma should recompute full width after VirtualBox resolution changes",
  );
  assert.equal(panel.alignment, "center");
  assert.deepEqual(
    added,
    [
      "org.kde.plasma.panelspacer",
      "org.kde.plasma.kickoff",
      "org.kde.plasma.icontasks",
      "org.kde.plasma.panelspacer",
      "org.kde.plasma.marginsseparator",
      "org.kde.plasma.systemtray",
      "org.kde.plasma.digitalclock",
      "org.kde.plasma.minimizeall",
    ],
    "the Windows 11 taskbar must centre Start + tasks between two expanding spacers and keep the tray on the right",
  );
  assert.equal(
    panel.minimumLength,
    undefined,
    "do not pin the minimum length to the first-boot pixel width",
  );
  assert.equal(
    panel.maximumLength,
    undefined,
    "do not pin the maximum length to the first-boot pixel width",
  );
  assert.equal(
    panel.length,
    undefined,
    "do not pin an absolute length that becomes stale after a resolution change",
  );
  assert.equal(writes.get("org.kde.plasma.icontasks:launchers"), "");
  assert.equal(
    writes.get("org.kde.plasma.minimizeall:icon"),
    "user-desktop-symbolic",
    "the Show Desktop button must use the desktop icon",
  );
  assert.equal(
    writes.get("org.kde.plasma.kickoff:favorites"),
    "preferred://browser,applications:ezhou-ai.desktop",
    "r46: the initial Favorites list must contain exactly the browser and local AI",
  );
  assert.equal(
    writes.get("org.kde.plasma.kickoff:favoritesPortedToKAstats"),
    false,
    "the browser-only list must be ported on the first login",
  );
  assert.equal(desktop.wallpaperPlugin, "org.kde.image");
  assert.equal(
    writes.get("desktop:Image"),
    "file:///usr/share/backgrounds/ezhou/wallpaper.png",
  );
  assert.equal(
    writes.get("desktop:FillMode"),
    2,
    "the brand wallpaper must use scaled-and-cropped output",
  );
  assert.deepEqual(removed, [
    "org.kde.plasma.pager",
    "org.kde.plasma.kimpanel",
  ]);
  assert.equal(writes.get("org.kde.plasma.digitalclock:dateDisplayFormat"), 2);
  assert.equal(writes.get("org.kde.plasma.digitalclock:use24hFormat"), 2);
  assert.equal(
    writes.get("tray:shownItems"),
    "org.kde.plasma.clipboard,Fcitx,org.kde.plasma.notifications",
    "the notification bell and Fcitx language indicator must be pinned beside the clock",
  );
  assert.doesNotMatch(
    writes.get("tray:hiddenItems"),
    /org\.kde\.plasma\.notifications/,
    "the notification bell must not be collapsed into the overflow menu",
  );
  assert.doesNotMatch(
    writes.get("tray:disabledStatusNotifiers"),
    /org\.kde\.plasma\.notifications/,
    "the notification bell must not be disabled",
  );
  assert.match(writes.get("tray:hiddenItems"), /org\.kde\.plasma\.devicenotifier/);
  assert.doesNotMatch(
    writes.get("tray:hiddenItems"),
    /(^|,)Fcitx(,|$)/,
    "pinning must remove Fcitx from the overflow menu",
  );
  assert.equal(
    writes.get("tray:disabledStatusNotifiers"),
    "example-notifier",
    "Fcitx must not be disabled as a StatusNotifier item",
  );
  assert.equal(
    writes.get("desktop:arrangement"),
    1,
    "desktop icons must fill a column top-to-bottom",
  );
  assert.match(writes.get("desktop:positions"), /my-computer\.desktop/);
  assert.match(writes.get("desktop:positions"), /trash\.desktop/);
  assert.match(
    writes.get("desktop:positions"),
    /desktop:\/ezhou-ai\.desktop/,
    "the local AI launcher must have a fixed desktop grid position",
  );
  assert.equal(
    writes.get("org.kde.plasma.kickoff:icon"),
    "ezhou-win11-start",
    "the Start button should use the Windows 11-style Fluent four-pane mark",
  );
});

test("local AI gets a trusted desktop launcher for every installed user", () => {
  // The Calamares users module seeds a new account from /etc/skel. The brand
  // hook is the single place that turns the application-menu entries into
  // desktop icons, so it must copy the AI launcher alongside the browser and
  // app center entries; otherwise the installed system has no AI desktop icon.
  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0100-ezhou-brand.hook.chroot"),
    "utf8",
  );
  assert.match(
    hook,
    /for app in [^\n]*\bezhou-ai\b[^\n]*; do/,
    "the desktop launcher loop must include ezhou-ai",
  );
  const launcher = parseConfig(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/share/applications/ezhou-ai.desktop",
    ),
  );
  assert.equal(value(launcher, "Desktop Entry", "Type"), "Application");
  assert.equal(
    value(launcher, "Desktop Entry", "Exec"),
    "/usr/local/bin/ezhou-ai-desktop",
  );
  assert.equal(
    value(launcher, "Desktop Entry", "Icon"),
    "/usr/share/pixmaps/ezhou-logo.png",
  );
  assert.equal(value(launcher, "Desktop Entry", "Terminal"), "false");
  assert.match(
    fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8"),
    /etc\/skel\/Desktop\/ezhou-ai\.desktop/,
    "ISO verification must guard the installed AI desktop entry",
  );
});

test("Fcitx defaults ship a Pinyin profile with clear Chinese and English text indicators", () => {
  const fcitxRoot = path.join(
    rootDir,
    "overlay/includes.chroot/etc/skel/.config/fcitx5",
  );
  const profile = parseConfig(path.join(fcitxRoot, "profile"));
  assert.equal(value(profile, "Groups/0", "Name"), "Default");
  assert.equal(value(profile, "Groups/0", "Default Layout"), "us");
  assert.equal(value(profile, "Groups/0", "DefaultIM"), "pinyin");
  assert.equal(value(profile, "Groups/0/Items/0", "Name"), "keyboard-us");
  assert.equal(value(profile, "Groups/0/Items/1", "Name"), "pinyin");
  assert.equal(value(profile, "GroupOrder", "0"), "Default");

  const classicUiPath = path.join(fcitxRoot, "conf/classicui.conf");
  const classicUi = fs.readFileSync(classicUiPath, "utf8");
  assert.match(classicUi, /^PreferTextIcon=True$/m);
  assert.match(classicUi, /^UseInputMethodLanguageToDisplayText=True$/m);
  assert.match(classicUi, /^TrayFont="Inter Bold 10"$/m);

  const autostart = parseConfig(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/xdg/autostart/ezhou-fcitx5.desktop",
    ),
  );
  assert.equal(value(autostart, "Desktop Entry", "Type"), "Application");
  assert.equal(
    value(autostart, "Desktop Entry", "Exec"),
    "/usr/local/bin/ezhou-fcitx5-start",
    "Fcitx must start with the KDE session without relying on a package autostart file",
  );
  assert.equal(value(autostart, "Desktop Entry", "OnlyShowIn"), "KDE;");
  assert.equal(
    value(autostart, "Desktop Entry", "X-GNOME-Autostart-enabled"),
    "true",
  );
  assert.equal(value(autostart, "Desktop Entry", "Name"), "Ezhou Pinyin");
  assert.equal(value(autostart, "Desktop Entry", "Name[zh_CN]"), "鄂州拼音");
  assert.doesNotMatch(
    fs.readFileSync(
      path.join(
        rootDir,
        "overlay/includes.chroot/etc/xdg/autostart/ezhou-fcitx5.desktop",
      ),
      "utf8",
    ),
    /^(?:Name|Comment)(?:\[zh_CN\])?=.*Fcitx/im,
  );

  const hotkeys = parseConfig(path.join(fcitxRoot, "config"));
  assert.equal(value(hotkeys, "Hotkey/TriggerKeys", "0"), "Control+space");
  assert.equal(value(hotkeys, "Hotkey/TriggerKeys", "1"), "Super+space");
  assert.equal(value(hotkeys, "Hotkey/AltTriggerKeys", "0"), "Shift_L");
  assert.equal(value(hotkeys, "Hotkey/AltTriggerKeys", "1"), "Shift_R");
  assert.equal(
    hotkeys.get("Hotkey/EnumerateGroupForwardKeys")?.size || 0,
    0,
    "the stock Super+space group switch must be cleared so Win+Space can toggle Pinyin",
  );
  assert.equal(
    hotkeys.get("Hotkey/EnumerateGroupBackwardKeys")?.size || 0,
    0,
  );
  assert.equal(
    value(hotkeys, "Behavior", "ActiveByDefault"),
    "True",
    "fcitx5 must start active in Pinyin so typing works without pressing Ctrl+Space first",
  );
});

test("existing Fcitx profiles gain Windows-style hotkeys once", () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-fcitx-hotkeys-"));
  try {
    const configDir = path.join(temp, "fcitx5");
    fs.mkdirSync(configDir, { recursive: true });
    const configPath = path.join(configDir, "config");
    fs.writeFileSync(
      configPath,
      "[Hotkey/TriggerKeys]\n0=Control+space\n\n[Hotkey]\nSomeKey=SomeValue\n",
    );
    const helper = path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/libexec/ezhou-fcitx-hotkeys",
    );
    const env = { ...process.env, XDG_CONFIG_HOME: temp };
    let result = spawnSync(python, [helper], { encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
    const first = fs.readFileSync(configPath, "utf8");
    assert.match(first, /^# Ezhou Windows-style input hotkeys v1$/m);
    assert.match(first, /^1=Super\+space$/m);
    assert.match(first, /^1=Shift_R$/m);
    assert.match(first, /^SomeKey=SomeValue$/m);
    assert.doesNotMatch(first, /EnumerateGroupForwardKeys\]\n[^\[]*=\S/);

    result = spawnSync(python, [helper], { encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.readFileSync(configPath, "utf8"), first);
  } finally {
    fs.rmSync(temp, { recursive: true, force: true });
  }
});

test("newly installed applications are added to Kickoff favorites in install-time order", () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-favorites-"));
  try {
    const appsDir = path.join(temp, "apps");
    const configHome = path.join(temp, "config");
    const dataHome = path.join(temp, "data");
    fs.mkdirSync(appsDir, { recursive: true });
    fs.mkdirSync(configHome, { recursive: true });
    fs.mkdirSync(dataHome, { recursive: true });
    const desktop = (name, extra = "") =>
      `[Desktop Entry]\nType=Application\nName=${name}\nExec=/bin/true\n${extra}`;
    fs.writeFileSync(path.join(appsDir, "base.desktop"), desktop("Base"));
    fs.writeFileSync(path.join(appsDir, "new.desktop"), desktop("New"));
    fs.writeFileSync(
      path.join(appsDir, "hidden.desktop"),
      desktop("Hidden", "NoDisplay=true\n"),
    );
    const baseline = path.join(temp, "baseline.txt");
    fs.writeFileSync(baseline, "base.desktop\n");
    const state = path.join(temp, "state.json");
    const database = path.join(temp, "database");
    const calls = path.join(temp, "qdbus-calls.log");
    const qdbus =
      process.platform === "win32"
        ? path.join(temp, "fake-qdbus.cmd")
        : path.join(temp, "fake-qdbus.sh");
    if (process.platform === "win32") {
      fs.writeFileSync(
        qdbus,
        `@echo off\r\necho %*>>"${calls}"\r\nexit /b 0\r\n`,
      );
    } else {
      fs.writeFileSync(
        qdbus,
        `#!/bin/sh\nprintf '%s\\n' "$*" >> '${calls}'\nexit 0\n`,
      );
      fs.chmodSync(qdbus, 0o755);
    }
    const dbCreator = [
      "import sqlite3, sys",
      "c = sqlite3.connect(sys.argv[1])",
      "c.execute('CREATE TABLE ResourceLink (targettedResource TEXT, initiatingAgent TEXT)')",
      "c.execute('INSERT INTO ResourceLink VALUES (?, ?)', ('applications:base.desktop', 'org.kde.plasma.favorites.applications'))",
      "c.commit()",
      "c.close()",
    ].join("\n");
    let result = spawnSync(python, ["-c", dbCreator, database], {
      encoding: "utf8",
    });
    assert.equal(result.status, 0, result.stderr);
    fs.writeFileSync(
      path.join(configHome, "kactivitymanagerd-statsrc"),
      `[Favorites-org.kde.plasma.kickoff.favorites.instance-3-global]\nordering=applications:base.desktop,\n`,
    );
    fs.writeFileSync(
      path.join(configHome, "plasma-org.kde.plasma.desktop-appletsrc"),
      "[Containments][1][Applets][3]\nplugin=org.kde.plasma.kickoff\n",
    );
    const sync = path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/bin/ezhou-sync-favorites",
    );
    const env = {
      ...process.env,
      XDG_CONFIG_HOME: configHome,
      XDG_DATA_HOME: dataHome,
      EZHOU_FAVORITE_APPLICATION_DIRS: appsDir,
      EZHOU_FAVORITE_BASELINE: baseline,
      EZHOU_FAVORITE_STATE: state,
    EZHOU_FAVORITE_DATABASE: database,
    EZHOU_FAVORITE_QDBUS: qdbus,
    EZHOU_FAVORITE_DESKTOP_DIR: path.join(temp, "desktop"),
  };
    result = spawnSync(python, [sync, "--quiet"], { encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
    const callsText = fs.readFileSync(calls, "utf8");
    assert.match(callsText, /LinkResourceToActivity/);
    assert.match(callsText, /applications:new\.desktop/);
    assert.match(callsText, /:global/);
    assert.doesNotMatch(callsText, /hidden\.desktop/);
    assert.match(
      fs.readFileSync(path.join(configHome, "kactivitymanagerd-statsrc"), "utf8"),
      /^ordering=applications:new\.desktop,applications:base\.desktop$/m,
    );
    assert.deepEqual(
      JSON.parse(fs.readFileSync(state, "utf8")).processed,
      ["applications:new.desktop"],
    );
    assert.ok(
      fs.existsSync(path.join(temp, "desktop", "new.desktop")),
      "r47: a newly installed application must also get a Desktop icon",
    );
    assert.equal(
      fs.existsSync(path.join(temp, "desktop", "base.desktop")),
      false,
      "shipped baseline applications must not flood the Desktop",
    );

    const callsBefore = callsText;
    result = spawnSync(python, [sync, "--quiet"], { encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(
      fs.readFileSync(calls, "utf8"),
      callsBefore,
      "a user-removed or already-processed favorite must not be linked again",
    );
  } finally {
    fs.rmSync(temp, { recursive: true, force: true });
  }
});

test("login avatar and icon assets are square and keep the complete seal visible", () => {
  const squareAssets = new Map([
    ["overlay/includes.chroot/usr/share/pixmaps/ezhou-avatar.png", 512],
    ["overlay/includes.chroot/usr/local/share/ezhou/brand-icon.png", 512],
    ["branding/generated/ezhou-avatar.png", 512],
    ["branding/generated/ezhou-brand-icon.png", 512],
    ["overlay/includes.chroot/usr/share/icons/hicolor/48x48/apps/ezhou-logo.png", 48],
    ["overlay/includes.chroot/usr/share/icons/hicolor/64x64/apps/ezhou-logo.png", 64],
    ["overlay/includes.chroot/usr/share/icons/hicolor/128x128/apps/ezhou-logo.png", 128],
    ["overlay/includes.chroot/usr/share/icons/hicolor/256x256/apps/ezhou-logo.png", 256],
  ]);
  for (const [relative, expected] of squareAssets) {
    const size = pngSize(path.join(rootDir, relative));
    assert.equal(
      size.width,
      expected,
      `${relative} must be square so the tall seal is never stretched or cropped`,
    );
    assert.equal(size.height, expected);
  }

  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0060-ezhou-user.hook.chroot"),
    "utf8",
  );
  assert.match(
    hook,
    /FACE_SRC=\/usr\/share\/pixmaps\/ezhou-avatar\.png/,
    "SDDM/KDE avatars must use the padded square asset, not the tall seal",
  );
  assert.match(
    hook,
    /rm -f "\$home\/\.face\.icon"[\s\S]*install -m 0644 "\$FACE_SRC" "\$home\/\.face\.icon"/,
    "the avatar install must replace a stale .face.icon symlink with a regular file",
  );

  const installer = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/share/ezhou/calamares/branding.desc",
    ),
    "utf8",
  );
  assert.match(installer, /productLogo:\s+"brand-icon\.png"/);
  assert.match(installer, /productIcon:\s+"brand-icon\.png"/);

  const packages = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0001-ezhou-packages.hook.chroot"),
    "utf8",
  );
  assert.match(
    packages,
    /^\s*plasma-wallpapers-addons\s*\\$/m,
    "dynamic wallpaper plugins must be explicitly installed",
  );
});

test("Pinyin control modules and branded visible labels are installed", () => {
  const packages = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0001-ezhou-packages.hook.chroot"),
    "utf8",
  );
  for (const pkg of ["kde-config-fcitx5", "fcitx5-config-qt", "kinfocenter"]) {
    assert.match(packages, new RegExp(`^\\s*${pkg}\\s*\\\\$`, "m"));
  }

  const hook = path.join(
    rootDir,
    "overlay/hooks/normal/0110-ezhou-brand-surfaces.hook.chroot",
  );
  const helper = path.join(
    rootDir,
    "overlay/includes.chroot/usr/local/libexec/ezhou-brand-surfaces",
  );
  const rules = path.join(
    rootDir,
    "overlay/includes.chroot/usr/local/share/ezhou/i18n/zh_CN-brand.rules",
  );
  assert.match(fs.readFileSync(hook, "utf8"), /kcm_fcitx5\.so/);
  assert.match(fs.readFileSync(hook, "utf8"), /ezhou-brand-surfaces/);

  const menu = parseConfig(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/share/applications/ezhou-pinyin.desktop",
    ),
  );
  assert.equal(value(menu, "Desktop Entry", "Name"), "Ezhou Pinyin");
  assert.equal(value(menu, "Desktop Entry", "Name[zh_CN]"), "鄂州拼音");
  assert.equal(
    value(menu, "Desktop Entry", "Exec"),
    "/usr/bin/fcitx5-configtool",
    "the menu entry must use Fcitx's dispatcher so KCM and Qt fallback both work",
  );
  assert.equal(value(menu, "Desktop Entry", "Icon"), "input-keyboard");

  const installer = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/bin/ezhou-installer",
    ),
    "utf8",
  );
  assert.doesNotMatch(
    installer,
    /DETAIL=|\$DETAIL|show_message[^\n]*calamares/i,
    "fatal dialogs must not expose raw Qt/KDE/Calamares diagnostics",
  );
  assert.match(installer, /show_message "暂时无法启动安装程序。/);
  const windowsLauncher = parseConfig(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/share/applications/ezhou-windows-app.desktop",
    ),
  );
  assert.equal(
    value(windowsLauncher, "Desktop Entry", "Name[zh_CN]"),
    "打开 Windows 程序",
  );
  assert.doesNotMatch(
    value(windowsLauncher, "Desktop Entry", "Keywords[zh_CN]"),
    /Bottles|Wine/,
  );
  for (const helperName of [
    "ezhou-windows-open",
    "ezhou-windows-init",
    "ezhou-windows-run",
  ]) {
    const helperText = fs.readFileSync(
      path.join(rootDir, "overlay/includes.chroot/usr/local/bin", helperName),
      "utf8",
    );
    assert.doesNotMatch(
      helperText,
      /\bDETAIL=|\$DETAIL|\bdetail=/,
      `${helperName} must keep raw diagnostics in its log`,
    );
    assert.doesNotMatch(
      helperText,
      /^(?:\s*show_error|\s*fail\s+\d)[^\n]*(?:Bottles|Wine|Flatpak|bottles-cli)/im,
      `${helperName} user-facing errors must not expose compatibility internals`,
    );
  }

  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-brand-surfaces-"));
  try {
    const applications = path.join(root, "usr/share/applications");
    const locales = path.join(root, "usr/share/locale/zh_CN/LC_MESSAGES");
    const cursorTheme = path.join(root, "usr/share/icons/breeze_cursors");
    fs.mkdirSync(applications, { recursive: true });
    fs.mkdirSync(locales, { recursive: true });
    fs.mkdirSync(cursorTheme, { recursive: true });

    fs.writeFileSync(
      path.join(applications, "kcm_fcitx5.desktop"),
      [
        "[Desktop Entry]",
        "Type=Service",
        "Name=Fcitx 5",
        "Name[zh_CN]=Fcitx 5",
        "Name[fr]=Fcitx 5",
        "GenericName=Configure Input Method",
        "GenericName[zh_CN]=配置输入法",
        "Comment=Configure Fcitx",
        "X-KDE-Keywords[zh_CN]=fcitx,小企鹅,输入法",
        "Exec=systemsettings kcm_fcitx5",
        "",
      ].join("\n"),
    );
    for (const entry of [
      "fcitx5-configtool.desktop",
      "fcitx5-wayland-launcher.desktop",
      "org.fcitx.Fcitx5.desktop",
      "org.fcitx.fcitx5-config-qt.desktop",
      "org.fcitx.fcitx5-migrator.desktop",
      "kbd-layout-viewer5.desktop",
    ]) {
      fs.writeFileSync(
        path.join(applications, entry),
        `[Desktop Entry]\nType=Application\nName=Fcitx 5\nExec=fcitx5\n`,
      );
    }
    fs.writeFileSync(
      path.join(cursorTheme, "index.theme"),
      "[Icon Theme]\nName=Breeze Cursors\nName[zh_CN]=Breeze 光标\nComment=KDE cursor theme\n",
    );
    fs.writeFileSync(
      path.join(locales, "fcitx5.mo"),
      makeMo([
        ["KDE Input Method Panel", "KDE 输入法面板"],
        ["Enable Blur on KWin", "KWin 下启用模糊"],
      ]),
    );
    fs.writeFileSync(
      path.join(locales, "fcitx5-configtool.mo"),
      makeMo([
        ["Fcitx 5 Configuration", "Fcitx 5 配置"],
        ["Fcitx 5 Migration Wizard", "Fcitx 5 迁移向导"],
      ]),
    );
    fs.writeFileSync(
      path.join(locales, "kcm_fcitx5.mo"),
      makeMo([
        ["Configure Fcitx 5", "配置 Fcitx 5"],
        ["Run Fcitx", "运行 Fcitx"],
      ]),
    );
    fs.writeFileSync(
      path.join(locales, "kcm_about-distro.mo"),
      makeMo([
        ["KDE Plasma Version:", "KDE Plasma 版本："],
        ["KDE Frameworks Version:", "KDE 程序框架版本："],
        ["Qt Version:", "Qt 版本："],
      ]),
    );

    const perl =
      process.env.EZHOU_PERL ||
      (process.platform === "win32"
        ? "C:\\Program Files\\Git\\usr\\bin\\perl.exe"
        : "perl");
    const result = spawnSync(
      perl,
      [
        helper.replaceAll("\\", "/"),
        root.replaceAll("\\", "/"),
        rules.replaceAll("\\", "/"),
      ],
      { cwd: rootDir, encoding: "utf8" },
    );
    assert.equal(result.status, 0, result.stderr);

    const kcm = parseConfig(path.join(applications, "kcm_fcitx5.desktop"));
    assert.equal(value(kcm, "Desktop Entry", "Name"), "Ezhou Pinyin");
    assert.equal(value(kcm, "Desktop Entry", "Name[zh_CN]"), "鄂州拼音");
    assert.equal(value(kcm, "Desktop Entry", "GenericName[zh_CN]"), "拼音输入法设置");
    assert.equal(kcm.get("Desktop Entry").has("Name[fr]"), false);
    assert.doesNotMatch(
      value(kcm, "Desktop Entry", "X-KDE-Keywords[zh_CN]"),
      /fcitx|小企鹅|KDE/,
    );
    for (const entry of [
      "fcitx5-configtool.desktop",
      "fcitx5-wayland-launcher.desktop",
      "org.fcitx.Fcitx5.desktop",
      "org.fcitx.fcitx5-config-qt.desktop",
      "org.fcitx.fcitx5-migrator.desktop",
      "kbd-layout-viewer5.desktop",
    ]) {
      assert.equal(
        value(parseConfig(path.join(applications, entry)), "Desktop Entry", "NoDisplay"),
        "true",
        `${entry} should not duplicate the Ezhou Pinyin launcher`,
      );
    }
    const cursor = parseConfig(path.join(cursorTheme, "index.theme"));
    assert.equal(value(cursor, "Icon Theme", "Name"), "Ezhou Pointer");
    assert.equal(value(cursor, "Icon Theme", "Name[zh_CN]"), "鄂州指针");

    const fcitxCatalog = fs.readFileSync(path.join(locales, "fcitx5.mo")).toString("utf8");
    assert.match(fcitxCatalog, /输入法面板/);
    assert.match(fcitxCatalog, /启用界面模糊/);
    assert.doesNotMatch(fcitxCatalog, /KDE 输入法面板|KWin 下启用模糊/);
    const configCatalog = fs
      .readFileSync(path.join(locales, "fcitx5-configtool.mo"))
      .toString("utf8");
    assert.match(configCatalog, /鄂州拼音设置/);
    assert.doesNotMatch(configCatalog, /Fcitx 5 配置|Fcitx 5 迁移向导/);
    const kcmCatalog = fs.readFileSync(path.join(locales, "kcm_fcitx5.mo")).toString("utf8");
    assert.match(kcmCatalog, /配置鄂州拼音/);
    assert.doesNotMatch(kcmCatalog, /配置 Fcitx 5|运行 Fcitx/);
    const aboutCatalog = fs
      .readFileSync(path.join(locales, "kcm_about-distro.mo"))
      .toString("utf8");
    assert.match(aboutCatalog, /桌面环境版本：/);
    assert.match(aboutCatalog, /界面框架版本：/);
    assert.match(aboutCatalog, /图形工具包版本：/);
    assert.doesNotMatch(aboutCatalog, /KDE Plasma 版本：|KDE 程序框架版本：/);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("Windows 11-style Start icon is a crisp vector with four Fluent-blue tiles", () => {
  const iconPath = path.join(
    rootDir,
    "overlay/includes.chroot/usr/share/icons/hicolor/scalable/apps/ezhou-win11-start.svg",
  );
  const svg = fs.readFileSync(iconPath, "utf8");
  assert.match(svg, /viewBox="0 0 24 24"/);
  assert.equal((svg.match(/<rect\b/g) || []).length, 4);
  assert.doesNotMatch(svg, /<image\b|href="https?:/);
  for (const blue of ["#50B8F5", "#2297EA", "#0F85DD", "#0874CE"]) {
    assert.match(svg, new RegExp(blue, "i"));
  }
});

test("live user setup ignores groups that are absent from a Lite image", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-live-user-"));
  try {
    const hook = fs.readFileSync(
      path.join(rootDir, "overlay/hooks/normal/0060-ezhou-user.hook.chroot"),
      "utf8",
    );
    const match = hook.match(
      /cat > "\$FAST_USER_SETUP" <<'EOF'\r?\n([\s\S]*?)\r?\nEOF/,
    );
    assert.ok(match, "could not locate embedded 0030-user-setup");
    const fakeBin = path.join(root, "bin");
    const state = path.join(root, "state");
    fs.mkdirSync(fakeBin);
    fs.mkdirSync(state);
    const argsLog = path.join(root, "useradd.args");
    fs.writeFileSync(
      path.join(fakeBin, "getent"),
      `#!/bin/sh\ncase "$2" in audio|sudo) exit 0;; *) exit 2;; esac\n`,
    );
    fs.writeFileSync(
      path.join(fakeBin, "useradd"),
      `#!/bin/sh\nprintf '%s\\n' "$@" > "\${TEST_ARGS_LOG}"\n`,
    );
    fs.chmodSync(path.join(fakeBin, "getent"), 0o755);
    fs.chmodSync(path.join(fakeBin, "useradd"), 0o755);

    const toPosix = (p) => {
      if (process.platform !== "win32") return p;
      return spawnSync(bash, ["-c", 'cygpath -u "$1"', "_", p], {
        encoding: "utf8",
      }).stdout.trim();
    };
    let script = match[1]
      .replace(
        ". /lib/live/config.sh",
        "pkg_is_installed() { return 0; }\ncomponent_was_executed() { return 1; }",
      )
      .replace(
        'if grep -q "^${LIVE_USERNAME}:" /etc/passwd; then',
        "if false; then",
      )
      .replaceAll("/var/lib/live/config", `${toPosix(state)}/liveconfig`);
    const scriptPath = path.join(root, "user-setup.sh");
    fs.writeFileSync(scriptPath, script);
    fs.chmodSync(scriptPath, 0o755);
    const result = runShell(scriptPath, [], {
      LIVE_USERNAME: "user",
      LIVE_USER_FULLNAME: "鄂州品牌网用户",
      LIVE_USER_DEFAULT_GROUPS: "audio missing-one sudo",
      PATH: `${toPosix(fakeBin)}:/usr/bin:/bin`,
      TEST_ARGS_LOG: toPosix(argsLog),
    });
    assert.equal(result.status, 0, result.stderr);
    const args = fs.readFileSync(argsLog, "utf8").trim().split(/\r?\n/);
    const groupsAt = args.indexOf("--groups");
    assert.notEqual(groupsAt, -1);
    assert.equal(args[groupsAt + 1], "audio,sudo");
    assert.equal(args.at(-1), "user");
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("ksplash seal stays in the empty top-left sky", () => {
  const hook = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/hooks/normal/0058-ezhou-windows11.hook.chroot",
    ),
    "utf8",
  );
  assert.match(
    hook,
    /id: logo\s+anchors\.left: parent\.left\s+anchors\.top: parent\.top/,
    "the splash seal must not be centered over the wallpaper calligraphy",
  );
  assert.doesNotMatch(
    hook,
    /id: logo\s+anchors\.centerIn/,
    "a centered splash seal covers the 腾飞吧鄂州 title",
  );
});

test("About System uses the Ezhou logo and Qt menus are readable", () => {
  const brandHook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0100-ezhou-brand.hook.chroot"),
    "utf8",
  );
  assert.match(brandHook, /cat > \/etc\/xdg\/kcm-about-distrorc/);
  assert.match(brandHook, /LogoPath=ezhou-logo/);
  assert.doesNotMatch(brandHook, /LogoPath=emblem-debian/);

  for (const theme of ["Fluent", "FluentDark"]) {
    const config = fs.readFileSync(
      path.join(
        rootDir,
        `overlay/includes.chroot/usr/share/Kvantum/Fluent/${theme}.kvconfig`,
      ),
      "utf8",
    );
    assert.match(config, /^\[Menu\][\s\S]*?^min_width=220$/m, theme);
    assert.match(config, /^\[MenuItem\][\s\S]*?^min_width=204$/m, theme);
    assert.match(config, /^\[MenuItem\][\s\S]*?^text.margin.left=12$/m, theme);
    assert.match(config, /^\[MenuItem\][\s\S]*?^text.margin.top=4$/m, theme);
  }
});

test("image forces Beijing time and provides the task manager app", () => {
  const packages = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0001-ezhou-packages.hook.chroot"),
    "utf8",
  );
  assert.match(packages, /^\s*plasma-systemmonitor\s*\\$/m);
  assert.match(packages, /^\s*tzdata\s*\\$/m);

  const brandHook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0100-ezhou-brand.hook.chroot"),
    "utf8",
  );
  assert.match(brandHook, /ln -sfn \/usr\/share\/zoneinfo\/Asia\/Shanghai \/etc\/localtime/);
  assert.match(brandHook, /printf 'Asia\/Shanghai\\n' > \/etc\/timezone/);
});

test("system-wide Kickoff favorites seed Chromium and the local AI assistant", () => {
  const config = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/xdg/kicker-extra-favoritesrc",
    ),
    "utf8",
  );
  assert.match(config, /^\[General\]$/m);
  assert.match(
    config,
    /^Prepend=preferred:\/\/browser;applications:ezhou-ai\.desktop$/m,
    "r46: Prepend is an XDG list; both visible applications must be seeded",
  );
  assert.match(
    config,
    /^IgnoreDefaults=true$/m,
    "KDE stock favorites (systemsettings, Dolphin, Discover) must be dropped",
  );
});

test("stock Kickoff favorites are cleaned and auto favorites sort by usage", () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-favorites-migrate-"));
  try {
    const appsDir = path.join(temp, "apps");
    const configHome = path.join(temp, "config");
    const dataHome = path.join(temp, "data");
    fs.mkdirSync(appsDir, { recursive: true });
    fs.mkdirSync(configHome, { recursive: true });
    fs.mkdirSync(dataHome, { recursive: true });
    const desktop = (name) =>
      `[Desktop Entry]\nType=Application\nName=${name}\nExec=/bin/true\n`;
    fs.writeFileSync(path.join(appsDir, "base.desktop"), desktop("Base"));
    fs.writeFileSync(path.join(appsDir, "old.desktop"), desktop("Old"));
    fs.writeFileSync(path.join(appsDir, "new.desktop"), desktop("New"));
    fs.utimesSync(path.join(appsDir, "old.desktop"), new Date(1000), new Date(1000));
    fs.utimesSync(path.join(appsDir, "new.desktop"), new Date(2000), new Date(2000));
    const baseline = path.join(temp, "baseline.txt");
    fs.writeFileSync(
      baseline,
      [
        "base.desktop",
        "systemsettings.desktop",
        "org.kde.dolphin.desktop",
        "org.kde.discover.desktop",
        "org.kde.kontact.desktop",
      ].join("\n") + "\n",
    );
    const state = path.join(temp, "state.json");
    const database = path.join(temp, "database");
    const calls = path.join(temp, "qdbus-calls.log");
    const qdbusImpl = path.join(temp, "fake-qdbus.py");
    const dbPath = database.replaceAll("\\", "/");
    const callsPath = calls.replaceAll("\\", "/");
    fs.writeFileSync(
      qdbusImpl,
      [
        "import sqlite3, sys",
        "args = sys.argv[1:]",
        `with open(r"${callsPath}", "a", encoding="utf-8") as f:`,
        "    f.write(' '.join(args) + '\\n')",
        "if len(args) >= 5:",
        "    method = args[2].split('.')[-1]",
        "    agent, resource = args[3], args[4]",
        `    c = sqlite3.connect(r"${dbPath}")`,
        "    if method == 'UnlinkResourceFromActivity':",
        "        c.execute('DELETE FROM ResourceLink WHERE initiatingAgent=? AND targettedResource=?', (agent, resource))",
        "    elif method == 'LinkResourceToActivity':",
        "        c.execute('INSERT OR IGNORE INTO ResourceLink VALUES (?, ?, ?)', (':global', agent, resource))",
        "    c.commit(); c.close()",
      ].join("\n"),
    );
    const qdbus =
      process.platform === "win32"
        ? path.join(temp, "fake-qdbus.cmd")
        : path.join(temp, "fake-qdbus.sh");
    if (process.platform === "win32") {
      fs.writeFileSync(
        qdbus,
        `@echo off\r\n"${python}" "${qdbusImpl}" %*\r\n`,
      );
    } else {
      fs.writeFileSync(
        qdbus,
        `#!/bin/sh\nexec "${python}" "${qdbusImpl}" "$@"\n`,
      );
      fs.chmodSync(qdbus, 0o755);
    }
    const dbCreator = [
      "import sqlite3, sys",
      "c = sqlite3.connect(sys.argv[1])",
      "c.execute('CREATE TABLE ResourceLink (usedActivity TEXT, initiatingAgent TEXT, targettedResource TEXT)')",
      "c.execute('CREATE TABLE ResourceEvent (usedActivity TEXT, initiatingAgent TEXT, targettedResource TEXT, start INTEGER, end INTEGER)')",
      "for res in ['preferred://browser', 'applications:systemsettings.desktop', 'applications:org.kde.dolphin.desktop', 'applications:org.kde.discover.desktop', 'org.kde.kontact.desktop']:",
      "    c.execute('INSERT INTO ResourceLink VALUES (?, ?, ?)', (':global', 'org.kde.plasma.favorites.applications', res))",
      "for i in range(4):",
      "    c.execute('INSERT INTO ResourceEvent VALUES (?, ?, ?, ?, ?)', ('act', 'org.kde.krunner', 'applications:old.desktop', 1000 + i, 1000 + i))",
      "c.execute('INSERT INTO ResourceEvent VALUES (?, ?, ?, ?, ?)', ('act', 'org.kde.krunner', 'applications:new.desktop', 2000, 2000))",
      "c.commit(); c.close()",
    ].join("\n");
    let result = spawnSync(python, ["-c", dbCreator, database], { encoding: "utf8" });
    assert.equal(result.status, 0, result.stderr);
    const stats = path.join(configHome, "kactivitymanagerd-statsrc");
    fs.writeFileSync(
      stats,
      "[Favorites-org.kde.plasma.kickoff.favorites.instance-3-global]\n" +
        "ordering=preferred://browser,org.kde.kontact.desktop,systemsettings.desktop,org.kde.dolphin.desktop,org.kde.discover.desktop\n",
    );
    fs.writeFileSync(
      path.join(configHome, "plasma-org.kde.plasma.desktop-appletsrc"),
      "[Containments][1][Applets][3]\nplugin=org.kde.plasma.kickoff\n",
    );
    const sync = path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/bin/ezhou-sync-favorites",
    );
    const env = {
      ...process.env,
      XDG_CONFIG_HOME: configHome,
      XDG_DATA_HOME: dataHome,
      EZHOU_FAVORITE_APPLICATION_DIRS: appsDir,
      EZHOU_FAVORITE_BASELINE: baseline,
      EZHOU_FAVORITE_STATE: state,
    EZHOU_FAVORITE_DATABASE: database,
    EZHOU_FAVORITE_QDBUS: qdbus,
    EZHOU_FAVORITE_DESKTOP_DIR: path.join(temp, "desktop"),
  };
    result = spawnSync(python, [sync, "--quiet"], { encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
    const callsText = fs.readFileSync(calls, "utf8");
    assert.match(callsText, /UnlinkResourceFromActivity.*systemsettings\.desktop/);
    assert.match(callsText, /UnlinkResourceFromActivity.*org\.kde\.dolphin\.desktop/);
    assert.match(callsText, /UnlinkResourceFromActivity.*org\.kde\.discover\.desktop/);
    assert.doesNotMatch(
      callsText,
      /UnlinkResourceFromActivity.*preferred:\/\/browser/,
    );
    assert.match(callsText, /LinkResourceToActivity.*applications:old\.desktop/);
    assert.match(callsText, /LinkResourceToActivity.*applications:new\.desktop/);
    assert.match(
      fs.readFileSync(stats, "utf8"),
      /^ordering=applications:old\.desktop,applications:new\.desktop,preferred:\/\/browser$/m,
      "the more frequently used app must sort ahead of the more recently installed one",
    );
    assert.ok(
      fs.existsSync(
        path.join(configHome, "ezhou-linux/favorite-defaults-cleaned-v1"),
      ),
    );
    const callsBefore = callsText;
    result = spawnSync(python, [sync, "--quiet"], { encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(
      fs.readFileSync(calls, "utf8"),
      callsBefore,
      "stock favorites cleanup and auto-favorite links must not repeat",
    );
  } finally {
    fs.rmSync(temp, { recursive: true, force: true });
  }
});

test("software-rendered KWin disables heavy effects", () => {
  const guard = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/bin/ezhou-kwin-software-guard",
    ),
    "utf8",
  );
  assert.match(guard, /llvmpipe/);
  assert.match(guard, /blurEnabled/);
  assert.match(guard, /backgroundcontrastEnabled/);
  const autostart = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/xdg/autostart/ezhou-kwin-software-guard.desktop",
    ),
    "utf8",
  );
  assert.match(autostart, /^Exec=\/usr\/local\/bin\/ezhou-kwin-software-guard$/m);
  assert.match(autostart, /^OnlyShowIn=KDE;$/m);
});

test("login association scan is one-shot and the update notifier is disabled", () => {
  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0100-ezhou-brand.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /org\.kde\.discover\.notifier\.desktop/);
  assert.match(hook, /Hidden=true/);
  const autostart = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/xdg/autostart/ezhou-file-associations.desktop",
    ),
    "utf8",
  );
  assert.match(
    autostart,
    /^Exec=\/usr\/local\/bin\/ezhou-file-associations --apply --scope user --quiet --once$/m,
  );
  const helper = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/bin/ezhou-file-associations",
    ),
    "utf8",
  );
  assert.match(helper, /--once/);
  assert.match(helper, /file-associations-v1/);
});

test("This PC opens a valid Dolphin location instead of the missing computer: worker", () => {
  const hook = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/hooks/normal/0100-ezhou-brand.hook.chroot",
    ),
    "utf8",
  );
  const block = hook.match(
    /cat > \/etc\/skel\/Desktop\/my-computer\.desktop <<'EOF'\n([\s\S]*?)\nEOF/,
  );
  assert.ok(block, "my-computer.desktop heredoc is missing");
  assert.match(block[1], /^Exec=dolphin$/m);
  assert.doesNotMatch(
    block[1],
    /computer:\//,
    "Debian 13 Dolphin has no computer: KIO worker; that URL fails to open",
  );
  assert.match(block[1], /^Name\[zh_CN\]=此电脑$/m);
  assert.match(block[1], /^Icon=ezhou-computer$/m);
  const verify = fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8");
  assert.match(verify, /\^Exec=dolphin\$/);
});

test("r43: taskbar shows Show Desktop; restart/shutdown live only on the lock screen", () => {
  const layout = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/share/ezhou/plasma/org.kde.plasma.desktop-layout.js"),
    "utf8",
  );
  assert.match(layout, /panel\.addWidget\("org\.kde\.plasma\.minimizeall"\)/);
  assert.match(layout, /writeConfig\("icon", "user-desktop-symbolic"\)/);
  assert.doesNotMatch(layout, /org\.ezhou\.power/);
  assert.doesNotMatch(layout, /"org\.kde\.plasma\.showdesktop"/, "the removed Show Desktop applet must not stay in the removal list");
  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0185-ezhou-live-lockscreen.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /ezhou-live-power-menu/);
  assert.match(hook, /sessionManagement\.requestReboot\(\)/);
  assert.match(hook, /sessionManagement\.requestShutdown\(\)/);
  assert.match(hook, /ezhouLockPowerButton/);
  assert.match(hook, /Menu \{/);
  const verify = fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8");
  assert.match(verify, /lock screen has the bottom-right restart\/shutdown power menu; taskbar has no power button/);
  assert.match(verify, /Start context menu keeps only alternatives and the center\/left position toggle/);
  assert.match(verify, /usr\/local\/bin\/ezhou-start-position/);
});

test("r46: menu visibility keeps only browser and local AI while preserving categories", () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-menu-visibility-"));
  try {
    const systemApps = path.join(temp, "usr/share/applications");
    const localApps = path.join(temp, "usr/local/share/applications");
    fs.mkdirSync(systemApps, { recursive: true });
    fs.mkdirSync(localApps, { recursive: true });
    const browser = "[Desktop Entry]\nType=Application\nName=Chromium Browser\nCategories=Network;WebBrowser;\nExec=chromium\n";
    const ai = "[Desktop Entry]\nType=Application\nName=Ezhou AI\nCategories=Utility;Office;\nExec=ezhou-ai-desktop\n";
    const settings = "[Desktop Entry]\nType=Application\nName=System Settings\nCategories=Settings;\nExec=systemsettings\n";
    const monitor = "[Desktop Entry]\nType=Application\nName=System Monitor\nCategories=System;Monitor;\nExec=plasma-systemmonitor\n";
    const alreadyHidden = "[Desktop Entry]\nType=Application\nName=Stock Chromium\nHidden=true\nExec=chromium\n";
    fs.writeFileSync(path.join(systemApps, "ezhou-browser.desktop"), browser);
    fs.writeFileSync(path.join(systemApps, "ezhou-ai.desktop"), ai);
    fs.writeFileSync(path.join(systemApps, "systemsettings.desktop"), settings);
    fs.writeFileSync(path.join(systemApps, "org.kde.plasma-systemmonitor.desktop"), monitor);
    fs.writeFileSync(path.join(localApps, "chromium.desktop"), alreadyHidden);
    const helper = path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/libexec/ezhou-app-menu-visibility",
    );
    let result = spawnSync(python, [helper, "--root", temp, "--check"], { encoding: "utf8" });
    assert.notEqual(result.status, 0, "visible system entries must fail the check before apply");
    result = spawnSync(python, [helper, "--root", temp], { encoding: "utf8" });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.readFileSync(path.join(systemApps, "ezhou-browser.desktop"), "utf8"), browser);
    assert.equal(fs.readFileSync(path.join(systemApps, "ezhou-ai.desktop"), "utf8"), ai);
    assert.equal(fs.readFileSync(path.join(localApps, "chromium.desktop"), "utf8"), alreadyHidden);
    for (const name of ["systemsettings.desktop", "org.kde.plasma-systemmonitor.desktop"]) {
      const text = fs.readFileSync(path.join(systemApps, name), "utf8");
      assert.match(text, /^NoDisplay=true$/m, `${name} must be hidden from menus`);
      assert.match(text, /^Categories=/m, `${name} must keep its Categories metadata`);
    }
    result = spawnSync(python, [helper, "--root", temp, "--check"], { encoding: "utf8" });
    assert.equal(result.status, 0, result.stderr);
    const hiddenOnce = fs.readFileSync(path.join(systemApps, "systemsettings.desktop"), "utf8");
    result = spawnSync(python, [helper, "--root", temp], { encoding: "utf8" });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(
      fs.readFileSync(path.join(systemApps, "systemsettings.desktop"), "utf8"),
      hiddenOnce,
      "menu hiding must be idempotent",
    );
    fs.rmSync(path.join(systemApps, "ezhou-ai.desktop"));
    result = spawnSync(python, [helper, "--root", temp, "--check"], { encoding: "utf8" });
    assert.notEqual(result.status, 0, "the local AI entry must stay present and visible");
  } finally {
    fs.rmSync(temp, { recursive: true, force: true });
  }
});

test("r46: About Ezhou stays a desktop action but has no Start-menu application entry", () => {
  const brandHook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0100-ezhou-brand.hook.chroot"),
    "utf8",
  );
  assert.doesNotMatch(
    brandHook,
    /cat > \/usr\/share\/applications\/ezhou-about\.desktop/,
    "the theme must not install an About application entry",
  );
  assert.match(brandHook, /rm -f \/usr\/share\/applications\/ezhou-about\.desktop/);
  const patcher = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou-patch-plasma-desktop"),
    "utf8",
  );
  assert.match(patcher, /text: i18n\("关于鄂州品牌网"\)/);
  assert.match(patcher, /ezhou-about/);
});

test("r46: build hook hides system applications and keeps the two allowed entries", () => {
  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0130-ezhou-favorite-apps.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /python3 \/usr\/local\/libexec\/ezhou-app-menu-visibility$/m);
  assert.match(hook, /python3 \/usr\/local\/libexec\/ezhou-app-menu-visibility --check$/m);
  assert.match(hook, /\/usr\/local\/libexec\/ezhou-app-menu-visibility/);
  const helper = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou-app-menu-visibility"),
    "utf8",
  );
  assert.match(helper, /ALLOWED = frozenset\(\{"ezhou-browser\.desktop", "ezhou-ai\.desktop"\}\)/);
  assert.match(helper, /NoDisplay=true/);
  const verify = fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8");
  assert.match(verify, /no About Ezhou entry in the Start menu/);
});

test("r46: performance tuning disables indexing/network wait and adds memory tuning", () => {
  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0190-ezhou-performance.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /\/etc\/systemd\/user\/kde-baloo\.service/);
  assert.match(hook, /ln -sfn \/dev\/null \/etc\/systemd\/user\/kde-baloo\.service/);
  assert.match(hook, /ln -sfn \/dev\/null \/etc\/systemd\/system\/NetworkManager-wait-online\.service/);
  assert.match(hook, /\/etc\/xdg\/autostart\/baloo_file\.desktop/);
  assert.match(hook, /Hidden=true/);
  const baloo = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/etc/xdg/baloofilerc"),
    "utf8",
  );
  assert.match(baloo, /^Indexing-Enabled=false$/m);
  const memory = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou-memory-tune"),
    "utf8",
  );
  assert.match(memory, /zramctl --find/);
  assert.match(memory, /swapon -p 100/);
  assert.match(memory, /\/proc\/sys\/vm\/swappiness/);
  const sysctl = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/etc/sysctl.d/90-ezhou-performance.conf"),
    "utf8",
  );
  assert.match(sysctl, /^vm\.vfs_cache_pressure = 50$/m);
  assert.match(sysctl, /^vm\.dirty_background_bytes = 67108864$/m);
  assert.match(sysctl, /^vm\.dirty_bytes = 268435456$/m);
  const service = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/etc/systemd/system/ezhou-memory-tune.service"),
    "utf8",
  );
  assert.match(service, /^ExecStart=\/usr\/local\/libexec\/ezhou-memory-tune$/m);
  assert.match(service, /^ConditionPathExists=!\//m);
  const guard = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-kwin-software-guard"),
    "utf8",
  );
  for (const key of [
    "kwin4_effect_fadingpopupsEnabled",
    "kwin4_effect_dialogparentEnabled",
    "kwin4_effect_maximizeEnabled",
    "kwin4_effect_scaleEnabled",
    "kwin4_effect_magiclampEnabled",
    "kwin4_effect_translucencyEnabled",
    "slidingpopupsEnabled",
  ]) {
    assert.ok(guard.includes(`"${key}"`), `software-renderer guard must disable ${key}`);
  }
});

test("r46: timesyncd is installed, enabled and configured with UTC RTC", () => {
  const packages = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0001-ezhou-packages.hook.chroot"),
    "utf8",
  );
  assert.match(packages, /^\s*systemd-timesyncd \\$/m);
  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0188-ezhou-time-sync.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /systemd-timesyncd\.service/);
  assert.match(hook, /NTP=ntp\.aliyun\.com ntp\.tencent\.com ntp\.ntsc\.ac\.cn/);
  assert.match(hook, /FallbackNTP=time\.cloudflare\.com pool\.ntp\.org/);
  assert.match(hook, /sysinit\.target\.wants\/systemd-timesyncd\.service/);
  assert.match(hook, /\nUTC\n/);
  const verify = fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8");
  assert.match(verify, /time sync daemon is enabled with Chinese NTP servers and the RTC is UTC/);
});

test("r50: installer sidebar uses QML brand colors, no About/Debug buttons and works without debug mode", () => {
  const brandDesc = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/share/ezhou/calamares/branding.desc",
    ),
    "utf8",
  );
  assert.match(brandDesc, /^sidebar: qml$/m);
  assert.match(brandDesc, /^\s*SidebarBackground:\s+"#0F6CBD"$/m);
  assert.match(brandDesc, /^\s*SidebarBackgroundCurrent:\s+"#FFFFFF"$/m);
  assert.match(brandDesc, /^\s*SidebarText:\s+"#E8F1FB"$/m);
  assert.match(brandDesc, /^\s*SidebarTextCurrent:\s+"#0F6CBD"$/m);
  for (const lowercaseKey of [
    "sidebarBackground",
    "sidebarText",
    "sidebarTextSelect",
  ]) {
    assert.doesNotMatch(
      brandDesc,
      new RegExp(`^\\s*${lowercaseKey}:`, "m"),
      `r50: Calamares 3.3 style key ${lowercaseKey} is invalid; the sidebar falls back to black`,
    );
  }
  const sidebar = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/share/ezhou/calamares/calamares-sidebar.qml",
    ),
    "utf8",
  );
  assert.match(sidebar, /model: ViewManager/);
  assert.match(sidebar, /ViewManager\.currentStepIndex/);
  assert.match(sidebar, /brand-icon\.png/);
  assert.match(sidebar, /#0F6CBD/);
  assert.match(sidebar, /#FFFFFF/);
  assert.doesNotMatch(
    sidebar,
    /metaArea|aboutArea|debugArea|qsTr\("About"\)|qsTr\("Debug"\)|debug\.about|debug\.toggle/,
    "r50: the installer sidebar must not expose About/Debug buttons",
  );
  const brandingHook = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/bin/ezhou-apply-installer-branding",
    ),
    "utf8",
  );
  assert.match(brandingHook, /calamares-sidebar\.qml/);
  const launcher = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-installer"),
    "utf8",
  );
  assert.doesNotMatch(
    launcher,
    /calamares --debug/,
    "r50: --debug enables Calamares' upstream Debug button and must not be passed",
  );
  const packages = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0001-ezhou-packages.hook.chroot"),
    "utf8",
  );
  assert.match(
    packages,
    /^\s*cracklib-runtime \\$/m,
    "r50: libpwquality needs the cracklib dictionary; --no-install-recommends skipped it",
  );
});

test("r52: installer has GRUB UEFI/BIOS modules and a simple alongside-Windows flow", () => {
  const packages = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0001-ezhou-packages.hook.chroot"),
    "utf8",
  );
  for (const pkg of [
    "grub-efi-amd64-bin",
    "grub-efi-amd64-signed",
    "shim-signed",
    "grub-pc-bin",
    "os-prober",
    "ntfs-3g",
  ]) {
    assert.match(
      packages,
      new RegExp(`^\\s*${pkg} \\\\$`, "m"),
      `r52: ${pkg} must be installed in the live rootfs; live-build only adds GRUB to the ISO after the squashfs`,
    );
  }
  assert.doesNotMatch(
    packages,
    /^\s*grub-(efi-amd64|pc) \\$/m,
    "r52: the grub-efi-amd64 and grub-pc metapackages conflict; use the -bin module packages instead",
  );
  assert.match(
    packages,
    /ln -s \.\.\/lib\/grub\/i386-pc\/grub-bios-setup \/usr\/sbin\/grub-bios-setup/,
    "r52: BIOS installs need /usr/sbin/grub-bios-setup, which the conflicting grub-pc meta would normally add",
  );
  const partition = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/calamares/modules/partition.conf",
    ),
    "utf8",
  );
  assert.match(partition, /^initialPartitioningChoice: alongside$/m);
  assert.match(partition, /^allowManualPartitioning: false$/m);
  assert.match(partition, /^enableLuksAutomatedPartitioning: false$/m);
  assert.match(partition, /^userSwapChoices:\n    - small$/m);
  assert.match(partition, /^initialSwapChoice: small$/m);
  assert.match(partition, /^defaultFileSystemType: "ext4"$/m);
  assert.match(partition, /^availableFileSystemTypes: \["ext4"\]$/m);
  assert.match(partition, /^lvm:\n    enable: false$/m);
  assert.doesNotMatch(
    partition,
    /^ +- (none|suspend|file)$/m,
    "r52: the novice flow should not show a swap choice dropdown",
  );
  const launcher = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-installer"),
    "utf8",
  );
  assert.match(launcher, /has_windows_partition\(\)/, "r52: detect NTFS/BitLocker Windows partitions");
  assert.match(launcher, /lsblk -no FSTYPE/);
  assert.match(launcher, /show_dualboot_guide/);
  assert.match(launcher, /并存安装/);
  assert.match(launcher, /抹除磁盘/);
  assert.match(launcher, /取代一个分区/);
  assert.match(launcher, /BitLocker/);
  const verify = fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8");
  assert.match(verify, /live rootfs contains GRUB UEFI\/BIOS modules, signed shim, os-prober and NTFS resize support/);
  assert.match(verify, /installer preselects alongside-Windows mode/);
  assert.match(verify, /installed GRUB auto-boots Ezhou Linux after a hidden 3-second timeout/);
});

test("r51: installer accepts any non-empty password and defaults location to China/Shanghai", () => {
  const users = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/calamares/modules/users.conf",
    ),
    "utf8",
  );
  assert.match(users, /^passwordRequirements:$/m);
  assert.match(users, /^\s+nonempty: true$/m);
  assert.match(users, /^\s+minLength: 1$/m);
  assert.match(users, /^\s+maxLength: -1$/m);
  assert.doesNotMatch(
    users,
    /^\s*libpwquality:/m,
    "r51: libpwquality dictionary/complexity checks must be disabled for normal passwords",
  );
  assert.match(users, /^\s+- sudo$/m, "installed user must remain in sudo group");
  assert.match(users, /^sudoersGroup:\s+sudo$/m);
  assert.match(users, /^setRootPassword: false$/m);
  assert.match(users, /^autologinGroup:\s+autologin$/m);
  const locale = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/etc/calamares/modules/locale.conf",
    ),
    "utf8",
  );
  assert.match(locale, /^region:\s+"Asia"$/m);
  assert.match(locale, /^zone:\s+"Shanghai"$/m);
  assert.match(locale, /^useSystemTimezone: false$/m);
  assert.doesNotMatch(
    locale,
    /^\s*geoip:/m,
    "r51: GeoIP must not override the China/Shanghai default location",
  );
  const verify = fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8");
  assert.match(verify, /installer accepts any non-empty user password/);
  assert.match(verify, /installer location defaults to China\/Shanghai/);
});

test("r53: installed systems remove live installer entries and get software-install fallbacks", () => {
  const finalizeBeforeSources = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0100-ezhou-brand.hook.chroot"),
    "utf8",
  );
  assert.match(finalizeBeforeSources, /chmod 0755 \/usr\/local\/libexec\/ezhou-deb-progress \\/);
  assert.match(finalizeBeforeSources, /\/usr\/local\/libexec\/ezhou-installed-finalize \\/);
  assert.match(finalizeBeforeSources, /\/usr\/local\/libexec\/ezhou-apt-install(?: \\)?$/m);
  assert.match(finalizeBeforeSources, /\/usr\/local\/libexec\/ezhou-uefi-boot-first$/m);
  const finalizeScript = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou-installed-finalize"),
    "utf8",
  );
  for (const entry of [
    "/usr/share/applications/install-debian.desktop",
    "/usr/share/applications/install-ezhou.desktop",
    "/etc/skel/Desktop/install-ezhou.desktop",
    "/home/*/Desktop/install-ezhou.desktop",
  ]) {
    assert.ok(
      finalizeScript.includes(entry),
      `r53: installed system must remove live-only installer entry ${entry}`,
    );
  }
  assert.match(finalizeScript, /debian-live-media\.list/);
  assert.match(finalizeScript, /trixie-security/);
  assert.match(finalizeScript, /update.*sources|software sources/i);
  const shellprocess = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/etc/calamares/modules/shellprocess.conf"),
    "utf8",
  );
  assert.match(shellprocess, /\/usr\/local\/libexec\/ezhou-installed-finalize/);
  assert.match(shellprocess, /\/usr\/local\/libexec\/ezhou-uefi-boot-first/);
  const bootFirst = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou-uefi-boot-first"),
    "utf8",
  );
  assert.match(bootFirst, /Ezhou_Linux/);
  assert.match(bootFirst, /efibootmgr -o/, "r53: make the Ezhou UEFI entry first when possible");
  assert.match(bootFirst, /-d \/sys\/firmware\/efi\/efivars|\[ -d \/sys\/firmware\/efi\/efivars \]/);
  const settings = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/etc/calamares/settings.conf"),
    "utf8",
  );
  assert.ok(
    settings.indexOf("  - sources-final\n") < settings.indexOf("  - shellprocess\n") &&
      settings.indexOf("  - shellprocess\n") < settings.indexOf("  - umount\n"),
    "r53: shellprocess must run after sources-final and before umount",
  );
  const aptHelper = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/libexec/ezhou-apt-install"),
    "utf8",
  );
  assert.match(aptHelper, /apt-get -o "\$lock_opt" install -y --allow-downgrades "\$@"/);
  assert.match(aptHelper, /DEBIAN_FRONTEND=noninteractive/);
  assert.match(aptHelper, /DPkg::Lock::Timeout=120/);
  const debInstaller = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-deb-install"),
    "utf8",
  );
  assert.match(debInstaller, /EZHOU_APT_HELPER/, "r53: allow tests to override the apt helper");
  assert.match(debInstaller, /pkexec.*helper|\[pkexec, helper, "install"/s);
  assert.match(debInstaller, /def _error_summary/);
  assert.match(debInstaller, /system apt fallback succeeded/);
  assert.match(debInstaller, /PackageKit 安装失败/);
  const appCenter = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-app-center"),
    "utf8",
  );
  assert.match(appCenter, /EZHOU_APT_HELPER/);
  assert.match(appCenter, /CommandWorker\(command, self, fallback\)/);
  assert.match(appCenter, /PackageKit 安装失败，正在改用系统 apt 安装/);
  assert.match(appCenter, /self\._run_command\(self\.fallback, last_lines\)/);
  const verify = fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8");
  assert.match(verify, /installed cleanup runs after sources-final, removes live installer icons and guarantees Debian apt sources/);
  assert.match(verify, /OK: App Center is the simplified category\/install\/progress store with a system-apt fallback/);
  assert.match(verify, /the English UEFI Firmware Settings GRUB entry is removed from the installed system/);
});
