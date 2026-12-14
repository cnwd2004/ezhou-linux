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
const bash =
  process.platform === "win32"
    ? process.env.EZHOU_BASH || "C:\\Program Files\\Git\\bin\\bash.exe"
    : "bash";

function runShell(script, args = [], env = {}) {
  const quotedScript = script.replaceAll("\\", "/");
  const command = `"$0" "$@"`;
  return spawnSync(
    bash,
    ["-c", command, quotedScript, ...args.map((arg) => arg.replaceAll("\\", "/"))],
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
    assert.ok(
      fs.existsSync(path.join(home, ".config/ezhou-theme-v7")),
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
      fs.existsSync(path.join(failedHome, ".config/ezhou-theme-v7")),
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
    const kickoffUi = path.join(
      root,
      "usr/share/plasma/plasmoids/org.kde.plasma.kickoff/contents/ui",
    );
    fs.mkdirSync(kickoffUi, { recursive: true });
    const kickoff = path.join(kickoffUi, "main.qml");
    fs.writeFileSync(
      kickoff,
      `PlasmoidItem {\n    Image {\n        source: Plasmoid.icon\n    }\n}\n`,
    );
    fs.writeFileSync(
      layer,
      `FocusScope {\n    property var sharedActions: ["newMenu", "paste", "undo", "emptyTrash"]\n    Component.onCompleted: {\n        Plasmoid.contextualActions.push(actionSeparator);\n    }\n}\n`,
    );
    fs.writeFileSync(
      main,
      `import QtQuick 2.15\nimport org.kde.plasma.core as PlasmaCore\n\nContainmentItem {\n    id: root\n}\n`,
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
    assert.match(
      fs.readFileSync(kickoff, "utf8"),
      /Plasmoid\.icon\.startsWith\("file:\/"\) \? Plasmoid\.icon : ""/,
    );

    const snapshot = [
      fs.readFileSync(layer, "utf8"),
      patched,
      fs.readFileSync(kickoff, "utf8"),
    ];
    result = runShell(patcher, [root]);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(
      [
        fs.readFileSync(layer, "utf8"),
        fs.readFileSync(main, "utf8"),
        fs.readFileSync(kickoff, "utf8"),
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

test("first-login layout keeps a full-width panel and right-side clock", () => {
  const calls = [];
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
  const panel = {
    screen: 0,
    widgets(type) {
      if (type === "org.kde.plasma.icontasks") return [icontasks];
      if (type === "org.kde.plasma.pager") return [unwanted[0]];
      if (type === "org.kde.plasma.kimpanel") return [unwanted[1]];
      if (type === "org.kde.plasma.showdesktop") return [unwanted[2]];
      if (type === "org.kde.plasma.digitalclock") return [clock];
      if (type === "org.kde.plasma.kickoff") return [launcher];
      if (type === "org.kde.plasma.systemtray") return [tray];
      return [];
    },
  };
  const trayContainment = makeWidget("tray");
  const desktop = makeWidget("desktop");
  desktop.screen = 0;
  desktop.wallpaperPlugin = "";
  const context = {
    gridUnit: 10,
    JSON,
    Math,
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

  assert.equal(panel.alignment, "left");
  assert.equal(panel.minimumLength, 1920);
  assert.equal(panel.maximumLength, 1920);
  assert.equal(panel.length, 1920);
  assert.equal(writes.get("org.kde.plasma.icontasks:launchers"), "");
  assert.deepEqual(removed, [
    "org.kde.plasma.pager",
    "org.kde.plasma.kimpanel",
    "org.kde.plasma.showdesktop",
  ]);
  assert.equal(writes.get("org.kde.plasma.digitalclock:dateDisplayFormat"), 2);
  assert.equal(writes.get("org.kde.plasma.digitalclock:use24hFormat"), 2);
  assert.match(writes.get("tray:hiddenItems"), /org\.kde\.plasma\.devicenotifier/);
  assert.equal(
    writes.get("desktop:arrangement"),
    1,
    "desktop icons must fill a column top-to-bottom",
  );
  assert.match(writes.get("desktop:positions"), /my-computer\.desktop/);
  assert.match(writes.get("desktop:positions"), /trash\.desktop/);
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
