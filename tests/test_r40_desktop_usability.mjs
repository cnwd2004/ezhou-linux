// r40 Windows-like desktop usability checks:
//   settings hub, Explorer-style Dolphin, Start menu pin/search/categories,
//   show-desktop button, wallpaper settings, desktop icon sort/align, refresh.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const python = process.env.PYTHON || (process.platform === "win32" ? "python" : "python3");
const pythonReady = spawnSync(python, ["--version"], { encoding: "utf8" }).status === 0;
const skip = !pythonReady;

function script(name) {
  return path.join(rootDir, "overlay/includes.chroot/usr/local/bin", name);
}

function read(relative) {
  return fs.readFileSync(path.join(rootDir, relative), "utf8");
}

function runPython(scriptPath, args, env = {}) {
  return spawnSync(python, [scriptPath, ...args], {
    cwd: rootDir,
    encoding: "utf8",
    env: { ...process.env, PYTHONUTF8: "1", ...env },
  });
}

test("r40: desktop usability scripts and menu integrations are wired", () => {
  for (const name of [
    "ezhou-settings",
    "ezhou-explorer",
    "ezhou-wallpaper-settings",
    "ezhou-desktop-icons",
    "ezhou-desktop-refresh",
    "ezhou-desktop-show",
    "ezhou-patch-dolphin",
    "ezhou-patch-kickoff-winux",
  ]) {
    const target = name.startsWith("ezhou-patch-")
      ? path.join(rootDir, "overlay/includes.chroot/usr/local/libexec", name)
      : script(name);
    assert.ok(fs.existsSync(target), `missing helper ${name}`);
  }
  const settings = read("overlay/includes.chroot/usr/local/bin/ezhou-settings");
  for (const category of ["系统", "个性化", "应用", "设备", "账户与安全", "更新与恢复"]) {
    assert.ok(settings.includes(`"label": "${category}"`), `missing settings category ${category}`);
  }
  assert.match(settings, /def _search/);
  assert.match(settings, /搜索设置/);
  assert.ok(fs.existsSync(path.join(rootDir, "overlay/includes.chroot/usr/local/share/applications/ezhou-settings.desktop")));

  const explorer = read("overlay/includes.chroot/usr/local/bin/ezhou-explorer");
  for (const key of ["\"ShowFullPath\": \"false\"", "\"EditableUrl\": \"false\"", "\"ShowStatusBar\"", "\"PlacesPanel\""]) {
    assert.ok(explorer.includes(key), `explorer defaults missing ${key}`);
  }
  assert.ok(fs.existsSync(path.join(rootDir, "overlay/includes.chroot/usr/local/share/applications/ezhou-explorer.desktop")));
  const dolphinPatch = read("overlay/includes.chroot/usr/local/libexec/ezhou-patch-dolphin");
  for (const action of ["go_back", "go_forward", "go_up", "go_home", "url_navigators", "toggle_search"]) {
    assert.ok(dolphinPatch.includes(`name="${action}"`), `dolphin toolbar missing ${action}`);
  }

  const layout = read("overlay/includes.chroot/usr/local/share/ezhou/plasma/org.kde.plasma.desktop-layout.js");
  assert.doesNotMatch(layout, /removeTypes\s*=\s*\[[^\]]*showdesktop/s);
  assert.match(layout, /panel\.addWidget\("org\.kde\.plasma\.showdesktop"\)/);
  assert.match(layout, /launchers\[l\]\.writeConfig\("alphaSort", true\)/);
  assert.match(layout, /launchers\[l\]\.writeConfig\("favoritesDisplay", 0\)/);
  assert.match(layout, /launchers\[l\]\.writeConfig\("applicationsDisplay", 1\)/);
  assert.match(layout, /ezhou-settings\.desktop/);

  const patcher = read("overlay/includes.chroot/usr/local/libexec/ezhou-patch-plasma-desktop");
  for (const action of ["壁纸设置", "显示桌面"]) {
    assert.ok(patcher.includes(`text: i18n("${action}")`), `context menu missing ${action}`);
  }
  assert.doesNotMatch(
    patcher,
    /ezhouAlignDataSource|ezhouSortNameDataSource|ezhouSortTypeDataSource|ezhouSortSizeDataSource|ezhouSortDateDataSource/,
    "desktop context menu must not contain the extra align/sort entries",
  );
  assert.doesNotMatch(patcher, /text: i18n\("自动对齐图标"\)/);
  const winuxPatcher = read("overlay/includes.chroot/usr/local/libexec/ezhou-patch-kickoff-winux");
  assert.match(winuxPatcher, /r41 Winux-style Kickoff applications page/);
  assert.match(winuxPatcher, /i18n\("Pinned"\)/);
  assert.match(winuxPatcher, /i18n\("Recent"\)/);
  assert.match(winuxPatcher, /i18n\("All apps"\)/);
  assert.match(winuxPatcher, /ezhou-winux-kickoff-background-v1/);
  assert.match(winuxPatcher, /visible: false\\n\s+checkable: true/);
  assert.match(patcher, /showAllAppsCategorized: false/);
  assert.match(patcher, /showRecentApps: true/);
  assert.match(patcher, /showFavoritesPlaceholder: false/);
  assert.match(patcher, /ezhou-kickoff-menu-v2/);
  const favoritesRc = read("overlay/includes.chroot/etc/xdg/kicker-extra-favoritesrc");
  assert.match(favoritesRc, /ezhou-settings\.desktop/);
  assert.match(
    favoritesRc,
    /^Prepend=preferred:\/\/browser;ezhou-explorer\.desktop;ezhou-ai\.desktop;ezhou-app-center\.desktop;ezhou-settings\.desktop$/m,
    "KConfig readXdgListEntry requires semicolon-separated favorites",
  );
  assert.ok(fs.existsSync(path.join(rootDir, "overlay/hooks/normal/0118-ezhou-desktop-usability.hook.chroot")));
  const vmAcceptance = path.join(rootDir, "scripts/vm-acceptance.sh");
  assert.ok(fs.existsSync(vmAcceptance), "VM acceptance script must exist");
  assert.ok(fs.existsSync(path.join(rootDir, "overlay/includes.chroot/usr/local/share/ezhou/vm-acceptance.sh")));
  assert.match(read("overlay/hooks/normal/0118-ezhou-desktop-usability.hook.chroot"), /ezhou-patch-kickoff-winux/);
  assert.ok(
    !read("configure.sh").split(/\r?\n/).some((line) => line.includes("ezhou-desktop-refresh")),
    "configure.sh must not delete the newly installed desktop refresh helper",
  );
});

test(
  "r40: Windows-style settings hub lists categories and provides search",
  { skip },
  () => {
    const listed = runPython(script("ezhou-settings"), ["--list", "--json"]);
    assert.equal(listed.status, 0, listed.stderr);
    const data = JSON.parse(listed.stdout);
    const ids = data.categories.map((item) => item.id);
    assert.deepEqual(ids, ["system", "personalization", "apps", "devices", "accounts", "update"]);
    assert.ok(data.categories.every((item) => item.items.length >= 2));
    const searched = runPython(script("ezhou-settings"), ["--search", "壁纸", "--json"]);
    assert.equal(searched.status, 0, searched.stderr);
    const result = JSON.parse(searched.stdout);
    assert.ok(result.items.some((item) => item.id === "wallpaper"));
    const icons = runPython(script("ezhou-settings"), ["--search", "图标对齐", "--json"]);
    assert.ok(JSON.parse(icons.stdout).items.some((item) => item.id === "desktop-icons"));
  },
);

test(
  "r40: Explorer wrapper writes Windows Explorer-like Dolphin defaults",
  { skip },
  () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-explorer-"));
    try {
      const env = {
        XDG_CONFIG_HOME: path.join(temp, "config"),
        XDG_STATE_HOME: path.join(temp, "state"),
        XDG_DATA_HOME: path.join(temp, "data"),
        HOME: path.join(temp, "home"),
      };
      let result = runPython(script("ezhou-explorer"), ["--sync-only", "--json"], env);
      assert.equal(result.status, 0, result.stderr);
      const data = JSON.parse(result.stdout);
      assert.equal(data.ok, true);
      assert.ok(data.command[0].endsWith("dolphin"));
      const mapped = runPython(
        script("ezhou-explorer"),
        ["--print-command", "--json", "computer:/"],
        env,
      );
      assert.equal(mapped.status, 0, mapped.stderr);
      assert.deepEqual(JSON.parse(mapped.stdout).command.slice(-1), ["/"]);
      const dolphinrc = fs.readFileSync(path.join(env.XDG_CONFIG_HOME, "dolphinrc"), "utf8");
      assert.match(dolphinrc, /^\[General\]$/m);
      assert.match(dolphinrc, /^ShowFullPath=false$/m);
      assert.match(dolphinrc, /^EditableUrl=false$/m);
      assert.match(dolphinrc, /^ShowStatusBar=1$/m);
      assert.match(dolphinrc, /^ShowTerminalPanel=false$/m);
      assert.match(dolphinrc, /^\[MainWindow\]$/m);
      assert.match(dolphinrc, /^ToolBarsMovable=false$/m);
      const state = fs.readFileSync(
        path.join(env.XDG_STATE_HOME, "dolphin", "dolphinstaterc"),
        "utf8",
      );
      assert.match(state, /^\[PlacesPanel\]$/m);
      assert.match(state, /^visible=true$/m);
      result = runPython(script("ezhou-explorer"), ["--sync-only", "--json"], env);
      assert.equal(JSON.parse(result.stdout).changed.length, 0, "sync is idempotent");
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "r40: wallpaper settings support custom path, display modes and state",
  { skip },
  () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-wallpaper-"));
    try {
      const image = path.join(temp, "custom.png");
      fs.writeFileSync(image, "PNG");
      const env = {
        XDG_CONFIG_HOME: path.join(temp, "config"),
        EZHOU_QDBUS: path.join(temp, "missing-qdbus"),
      };
      let result = runPython(script("ezhou-wallpaper-settings"), ["--get", "--json"], env);
      assert.equal(result.status, 0, result.stderr);
      let data = JSON.parse(result.stdout);
      assert.equal(data.mode, "fill");
      assert.equal(data.path, "/usr/share/backgrounds/ezhou/wallpaper.png");

      result = runPython(
        script("ezhou-wallpaper-settings"),
        ["--set", image, "--mode", "fit", "--json"],
        env,
      );
      assert.equal(result.status, 0, result.stderr);
      data = JSON.parse(result.stdout);
      assert.equal(data.ok, true);
      assert.equal(data.mode, "fit");
      assert.equal(data.fill_mode, 1);
      assert.match(data.path, /custom\.png$/);

      result = runPython(
        script("ezhou-wallpaper-settings"),
        ["--mode", "tile", "--json"],
        env,
      );
      assert.equal(result.status, 0, result.stderr);
      data = JSON.parse(result.stdout);
      assert.equal(data.mode, "tile");
      assert.equal(data.fill_mode, 3);
      assert.match(data.path, /custom\.png$/);

      result = runPython(script("ezhou-wallpaper-settings"), ["--get", "--json"], env);
      data = JSON.parse(result.stdout);
      assert.equal(data.mode, "tile");

      const source = read("overlay/includes.chroot/usr/local/bin/ezhou-wallpaper-settings");
      assert.match(source, /--add-preview/);
      assert.match(source, /preview/i);
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "r40: desktop icon align/sort actions generate correct Plasma scripts",
  { skip },
  () => {
    let result = runPython(
      script("ezhou-desktop-icons"),
      ["sort", "type", "--dry-run", "--json"],
    );
    assert.equal(result.status, 0, result.stderr);
    let data = JSON.parse(result.stdout);
    assert.equal(data.sort_mode, 3);
    assert.match(data.script, /writeConfig\("sortMode", 3\)/);
    assert.match(data.script, /writeConfig\("sortDesc", false\)/);

    result = runPython(
      script("ezhou-desktop-icons"),
      ["sort", "size", "--desc", "--dry-run", "--json"],
    );
    data = JSON.parse(result.stdout);
    assert.equal(data.sort_mode, 2);
    assert.equal(data.descending, true);
    assert.match(data.script, /writeConfig\("sortDesc", true\)/);

    for (const [name, mode] of [["name", 1], ["date", 4]]) {
      result = runPython(
        script("ezhou-desktop-icons"),
        ["sort", name, "--dry-run", "--json"],
      );
      data = JSON.parse(result.stdout);
      assert.equal(data.sort_mode, mode);
    }

    result = runPython(
      script("ezhou-desktop-icons"),
      ["align", "--dry-run", "--json"],
    );
    data = JSON.parse(result.stdout);
    assert.equal(data.action, "align");
    assert.match(data.script, /writeConfig\("sortMode", -1\)/);
    assert.match(data.script, /writeConfig\("positions", ""\)/);
  },
);

test(
  "r40: desktop refresh generates a real directory event and removes the marker",
  { skip },
  () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-refresh-"));
    try {
      const desktop = path.join(temp, "Desktop");
      fs.mkdirSync(desktop, { recursive: true });
      fs.writeFileSync(path.join(desktop, "file.txt"), "hello");
      fs.writeFileSync(path.join(desktop, ".directory"), "[Desktop Entry]\n");
      const before = fs.statSync(desktop).mtimeMs;
      const result = runPython(
        script("ezhou-desktop-refresh"),
        ["--json", "--no-dbus"],
        { EZHOU_DESKTOP_DIR: desktop },
      );
      assert.equal(result.status, 0, result.stderr);
      const data = JSON.parse(result.stdout);
      assert.equal(data.ok, true);
      assert.equal(data.marker_event, true);
      assert.ok(data.entries.includes("file.txt"));
      assert.equal(
        fs.readdirSync(desktop).filter((name) => name.startsWith(".ezhou-refresh-")).length,
        0,
        "temporary refresh marker must be removed",
      );
      assert.ok(
        fs.statSync(desktop).mtimeMs >= before,
        "directory timestamp must be updated",
      );

      const source = read("overlay/includes.chroot/usr/local/bin/ezhou-desktop-refresh");
      assert.match(source, /ezhouRefreshTick/);
      assert.match(source, /evaluateScript/);
      assert.match(source, /marker\.unlink/);
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "r40: Dolphin XMLGUI toolbar patch is idempotent",
  { skip },
  () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-dolphin-"));
    try {
      const dir = path.join(temp, "usr/share/kxmlgui6/dolphin");
      fs.mkdirSync(dir, { recursive: true });
      const rc = path.join(dir, "dolphinui.rc");
      fs.writeFileSync(
        rc,
        [
          '<?xml version="1.0"?>',
          '<gui name="dolphin" version="50">',
          '    <ToolBar noMerge="1" name="mainToolBar" >',
          '        <Action name="go_back" />',
          '        <Action name="hamburger_menu" />',
          '    </ToolBar>',
          "</gui>",
          "",
        ].join("\n"),
      );
      const patcher = path.join(
        rootDir,
        "overlay/includes.chroot/usr/local/libexec/ezhou-patch-dolphin",
      );
      let result = runPython(patcher, [temp]);
      assert.equal(result.status, 0, result.stderr);
      const patched = fs.readFileSync(rc, "utf8");
      assert.match(patched, /ezhou-explorer-toolbar-v1/);
      assert.match(patched, /Action name="go_up"/);
      assert.match(patched, /Action name="url_navigators"/);
      assert.match(patched, /Action name="toggle_search"/);
      result = runPython(patcher, [temp]);
      assert.equal(result.status, 0, result.stderr);
      assert.equal(fs.readFileSync(rc, "utf8"), patched, "patch must be idempotent");
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "r43: This PC uses the native Fluent window and real folder shortcuts",
  () => {
    const hook = read("overlay/hooks/normal/0100-ezhou-brand.hook.chroot");
    assert.match(hook, /Exec=\/usr\/local\/bin\/ezhou-this-pc/);
    assert.match(hook, /TryExec=\/usr\/local\/bin\/ezhou-this-pc/);
    const utility = read("overlay/includes.chroot/usr/local/bin/ezhou-this-pc");
    assert.match(utility, /ezhou-this-pc-window/);
    assert.match(utility, /os\.access\(launcher, os\.X_OK\)/);
    assert.match(utility, /except \(ImportError, OSError\)/,
      "a PyQt binding import/loading failure must take the Dolphin fallback");
    const window = read("overlay/includes.chroot/usr/local/bin/ezhou-this-pc-window");
    assert.match(window, /本地磁盘 \(Ezhou\)/);
    assert.match(window, /_explore.*os\.scandir/s);
    assert.doesNotMatch(window, /["']konsole|terminal|shell=True/);
    const view = read("overlay/includes.chroot/usr/local/share/ezhou/winux-shell/this-pc-view.qml");
    assert.match(view, /ApplicationWindow/);
    assert.match(view, /thisPcBridge\.listing\.items/);
    assert.match(view, /thisPcBridge\.search/);
    // All displayed glyphs are painted locally from the Fluent palette.
    assert.doesNotMatch(view, /[\u2300-\u23ff\u25a0-\u25ff]/);
    assert.doesNotMatch(view, /TextInput\s*\{|MouseArea\s*\{[^}]*onselect/i);
    assert.ok(!fs.existsSync(path.join(rootDir, "overlay/includes.chroot/usr/local/share/ezhou/winux-shell/ThisPC.qml")));
    const launcher = read("overlay/includes.chroot/usr/local/bin/ezhou-winux-launcher");
    assert.match(launcher, /if args\.this_pc:\s*return _this_pc\(\)/);
    assert.match(launcher, /contextAction[\s\S]*?\/usr\/local\/bin\/ezhou-desktop-new-folder[\s\S]*?\/usr\/local\/bin\/ezhou-display-settings/);
    assert.doesNotMatch(launcher.match(/contextAction[\s\S]*?def showContextMenu/)[0], /ezhou-desktop-terminal|terminal/);
    assert.doesNotMatch(read("overlay/includes.chroot/usr/local/share/ezhou/winux-shell/ContextMenu.qml"), /打开终端|"terminal"/);
    // Ordinary Plasma's desktop menu is separate from the optional Winux surface.
    assert.match(read("overlay/includes.chroot/usr/local/bin/ezhou-desktop-terminal"), /exec konsole/);
  },
);

test("r43: ISO includes the Python and QML runtime required by This PC", () => {
  const packages = read("overlay/hooks/normal/0001-ezhou-packages.hook.chroot");
  for (const name of [
    "python3-pyqt6",
    "python3-pyqt6.qtqml",
    "python3-pyqt6.qtquick",
    "qml6-module-qtquick",
    "qml6-module-qtquick-controls",
    "qml6-module-qtquick-layouts",
    "qml6-module-qtquick-window",
  ]) {
    assert.match(packages, new RegExp(`^  ${name.replaceAll(".", "\\.")} \\\\$`, "m"), `missing ${name}`);
  }
  assert.doesNotMatch(packages, /^\s+python3-pyqt6\.qml \\$/m, "this package does not exist in Trixie");
});

test(
  "r43: older Dolphin sessions hide the terminal without overwriting preferences",
  { skip },
  () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-terminal-"));
    try {
      const config = path.join(temp, "config");
      const state = path.join(temp, "state", "dolphin");
      fs.mkdirSync(config, { recursive: true });
      fs.mkdirSync(state, { recursive: true });
      fs.writeFileSync(
        path.join(config, "dolphinrc"),
        "[General]\nShowTerminalPanel=true\nKeepCustomSetting=yes\n",
      );
      fs.writeFileSync(
        path.join(state, "dolphinstaterc"),
        "[MainWindow]\nvisible=true\n[TerminalPanel]\nvisible=true\n",
      );
      const env = {
        XDG_CONFIG_HOME: config,
        XDG_STATE_HOME: path.join(temp, "state"),
        XDG_DATA_HOME: path.join(temp, "data"),
      };
      let result = runPython(script("ezhou-explorer"), ["--sync-only", "--json"], env);
      assert.equal(result.status, 0, result.stderr);
      assert.ok(JSON.parse(result.stdout).changed.includes("General.ShowTerminalPanel=false"));
      assert.match(fs.readFileSync(path.join(config, "dolphinrc"), "utf8"),
        /^ShowTerminalPanel=false$/m);
      assert.match(fs.readFileSync(path.join(config, "dolphinrc"), "utf8"),
        /^KeepCustomSetting=yes$/m);
      assert.match(fs.readFileSync(path.join(state, "dolphinstaterc"), "utf8"),
        /^\[TerminalPanel\]\r?\nvisible=false$/m);
      result = runPython(script("ezhou-explorer"), ["--sync-only", "--json"], env);
      assert.equal(result.status, 0, result.stderr);
      assert.deepEqual(JSON.parse(result.stdout).changed, []);
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);
