// Regression checks for the r38 desktop fixes:
//   1. system-tray notification icon rendering (scalable, theme-aware)
//   2. local AI model startup validation + login preload cache
//   3. automatic EXE/MSI detection and installation
//   4. flicker-free deb install, desktop icons and no success log popup
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";
import test from "node:test";

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const bash = process.platform === "win32"
  ? process.env.EZHOU_BASH || "C:\\Program Files\\Git\\bin\\bash.exe"
  : "bash";

function read(relative) {
  return fs.readFileSync(path.join(rootDir, relative), "utf8");
}

function shellSyntax(relative) {
  const result = spawnSync(bash, ["-n", path.join(rootDir, relative)], {
    encoding: "utf8",
  });
  assert.equal(result.status, 0, `${relative}: ${result.stderr}`);
}

test("r38: notification icon is scalable and adapts to light/dark color schemes", () => {
  const iconPath = "overlay/includes.chroot/usr/share/icons/Fluent/symbolic/status/notification-symbolic.svg";
  const icon = read(iconPath);
  assert.match(icon, /viewBox="0 0 16 16"/, "symbolic notification icon must scale to panel sizes");
  assert.doesNotMatch(icon, /fill="#363636"/, "notification bell must not hard-code one theme color");
  assert.match(icon, /ColorScheme-Text/);
  const newIcon = read(
    "overlay/includes.chroot/usr/share/icons/Fluent/symbolic/status/notification-new-symbolic.svg",
  );
  assert.match(newIcon, /ColorScheme-Highlight/);
  assert.match(newIcon, /fill="currentColor"/);
  // No duplicate XML attributes in the rewritten symbolic paths.
  for (const name of [
    "notification-symbolic.svg",
    "notification-new-symbolic.svg",
    "notification-disabled-symbolic.svg",
    "notification-disabled-new-symbolic.svg",
  ]) {
    const source = read(
      `overlay/includes.chroot/usr/share/icons/Fluent/symbolic/status/${name}`,
    );
    for (const tag of source.match(/<path\b[^>]*>/g) || []) {
      assert.ok((tag.match(/\bclass="/g) || []).length <= 1, `${name}: duplicate class attribute`);
    }
  }

  const aliaser = read(
    "overlay/includes.chroot/usr/local/libexec/ezhou-fluent-icon-aliases",
  );
  for (const target of ["16x16/panel", "22x22/panel", "24x24/panel", "32x32/status"]) {
    assert.match(aliaser, new RegExp(target.replace("/", "\\/")));
  }
  assert.match(aliaser, /preferences-desktop-notification-symbolic\.svg/);
  assert.match(aliaser, /notification-new-symbolic\.svg/);

  const svgz = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/share/plasma/desktoptheme/Fluent-light/icons/notification.svgz",
    ),
  );
  const svg = zlib.gunzipSync(svgz).toString("utf8");
  assert.match(svg, /<svg[\s\S]*viewBox="0 0 22 22"/);
  const plain = read(
    "overlay/includes.chroot/usr/share/plasma/desktoptheme/Fluent-light/icons/notification.svg",
  );
  assert.match(plain, /<svg[\s\S]*viewBox="0 0 22 22"/);

  const layout = read(
    "overlay/includes.chroot/usr/local/share/ezhou/plasma/org.kde.plasma.desktop-layout.js",
  );
  assert.match(layout, /org\.kde\.plasma\.notifications/);
  assert.match(layout, /shownItems/);
  assert.match(layout, /disabledStatusNotifiers/);
});

test("r38: local AI validates model integrity, runtime dependencies and permissions", () => {
  const ai = read("overlay/includes.chroot/usr/local/bin/ezhou-ai");
  for (const token of [
    "def _verify_model_file",
    "SHA-256 校验失败",
    "def _model_installed",
    "def _ensure_server_executable",
    "os.chmod(server, mode | 0o755)",
    "def _server_runtime_check",
    "LD_LIBRARY_PATH",
    "def _effective_server",
    "已自动选择已下载的模型",
    "vulkan-unusable",
    "def _service_diagnostics",
  ]) {
    assert.ok(ai.includes(token), `ezhou-ai missing ${token}`);
  }
  const resolveBlock = ai.slice(ai.indexOf("def _resolve_model("), ai.indexOf("def _sha256("));
  assert.match(resolveBlock, /_verify_model_file/);
  assert.match(resolveBlock, /_MODEL_TEXT_CATEGORIES|MODEL_TEXT_CATEGORIES/);
  assert.match(resolveBlock, /config\["model"\] = name/);
});

test("r38: local AI preloads the model list at login and opens instantly", () => {
  const ai = read("overlay/includes.chroot/usr/local/bin/ezhou-ai");
  for (const token of [
    "def _cmd_preload",
    "models-preload\\.json",
    '"preload"',
    '"--fast"',
    "def _load_hardware_cache",
    "def _save_hardware_cache",
    "HARDWARE_CACHE_TTL_SECONDS",
    "def _models_signature",
  ]) {
    assert.ok(ai.includes(token) || new RegExp(token).test(ai), `ezhou-ai missing ${token}`);
  }
  const service = read(
    "overlay/includes.chroot/etc/systemd/user/ezhou-ai-preload.service",
  );
  assert.match(service, /^ExecStart=\/usr\/local\/bin\/ezhou-ai preload$/m);
  assert.match(service, /^Type=oneshot$/m);
  const autostart = read(
    "overlay/includes.chroot/etc/xdg/autostart/ezhou-ai-preload.desktop",
  );
  assert.match(autostart, /^Exec=\/usr\/local\/bin\/ezhou-ai preload$/m);
  assert.match(autostart, /^NoDisplay=true$/m);
  const hook = read("overlay/hooks/normal/0170-ezhou-local-ai.hook.chroot");
  assert.match(hook, /ln -sfn \.\.\/ezhou-ai-preload\.service/);
  assert.match(hook, /\/etc\/systemd\/user\/default\.target\.wants\/ezhou-ai-preload\.service/);

  const rust = read("desktop/ezhou-ai/src/main.rs");
  assert.match(rust, /args\.push\("--fast"\)/);
  assert.match(rust, /args\.push\("--refresh"\)/);
});

test("r38: EXE/MSI detection is consistent across MIME, policy and desktop entry", () => {
  const desktop = read(
    "overlay/includes.chroot/usr/local/share/applications/ezhou-windows-app.desktop",
  );
  for (const mime of [
    "application/x-ms-dos-executable",
    "application/x-msdownload",
    "application/x-dosexec",
    "application/vnd.microsoft.portable-executable",
    "application/x-msi",
    "application/vnd.ms-msi",
  ]) {
    assert.ok(desktop.includes(mime), `desktop entry missing ${mime}`);
  }
  const mimeapps = read("overlay/includes.chroot/usr/local/share/ezhou/mimeapps.list");
  assert.match(mimeapps, /^application\/x-msdownload=ezhou-windows-app\.desktop$/m);
  assert.match(mimeapps, /^application\/vnd\.ms-msi=ezhou-windows-app\.desktop$/m);

  const policy = JSON.parse(
    read("overlay/includes.chroot/usr/local/share/ezhou/file-associations.json"),
  );
  const windowsRule = policy.rules.find((rule) =>
    rule.prefer?.includes("ezhou-windows-app.desktop"),
  );
  assert.ok(windowsRule, "file association policy must prefer the Windows launcher");
  assert.ok(windowsRule.match.includes("application/vnd.microsoft.portable-executable"));

  const mimeXml = read("overlay/includes.chroot/usr/share/mime/packages/ezhou-windows.xml");
  assert.match(mimeXml, /<glob pattern="\*\.exe"/);
  assert.match(mimeXml, /<glob pattern="\*\.msi"/);
  assert.match(mimeXml, /value="MZ"/);
  assert.match(mimeXml, /d0\\xcf\\x11\\xe0\\xa1\\xb1\\x1a\\xe1/);
});

test("r38: Windows executables automatically trigger the matching install flow", () => {
  shellSyntax("overlay/includes.chroot/usr/local/bin/ezhou-windows-open");
  shellSyntax("overlay/includes.chroot/usr/local/bin/ezhou-windows-init");
  const opener = read("overlay/includes.chroot/usr/local/bin/ezhou-windows-open");
  assert.match(opener, /d0cf11e0a1b11ae1/);
  assert.match(opener, /MZ|mz\*/);
  assert.match(opener, /msiexec \/i/);
  assert.match(opener, /\/qn/);
  assert.match(opener, /--install/);
  assert.match(opener, /\/S \/NORESTART/);
  assert.match(opener, /INSTALL_MODE=1/);
  assert.doesNotMatch(opener, /DETAIL=|\$DETAIL/);

  const init = read("overlay/includes.chroot/usr/local/bin/ezhou-windows-init");
  assert.match(init, /flatpak install --user --noninteractive -y flathub/);
  assert.match(init, /RUNNER_SHA256/);
  assert.match(init, /sha256sum/);
  assert.match(init, /automatic compat install failed/);

  const autostart = read(
    "overlay/includes.chroot/etc/xdg/autostart/ezhou-windows-autostart.desktop",
  );
  assert.match(autostart, /^Exec=\/usr\/local\/bin\/ezhou-windows-autostart --daemon$/m);
  assert.match(autostart, /^NoDisplay=true$/m);
  const watcher = read(
    "overlay/includes.chroot/usr/local/bin/ezhou-windows-autostart",
  );
  assert.match(watcher, /b"\\xd0\\xcf\\x11\\xe0\\xa1\\xb1\\x1a\\xe1"/);
  assert.match(watcher, /b"MZ"/);
  assert.match(watcher, /--install.*--auto|"--install", "--auto"/);
  assert.equal(fs.existsSync(path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-windows-autostart")), true);
});

test("r38: deb install creates desktop icons, avoids flicker and drops the success log dialog", () => {
  const installer = read("overlay/includes.chroot/usr/local/bin/ezhou-deb-install");
  assert.doesNotMatch(
    installer,
    /安装完成：\{names\}\\n日志/,
    "success must not open a modal dialog that only shows the log path",
  );
  assert.match(installer, /notify-send/);
  assert.match(installer, /--scope", "user", "--quiet/);

  const finalizer = read("overlay/includes.chroot/usr/local/bin/ezhou-package-finalize");
  for (const token of [
    "def _create_desktop_icons",
    "def _user_desktop_dir",
    "X-Ezhou-Desktop-Icon=",
    "os.chmod(temporary_name, 0o755)",
    "metadata::trusted",
    "os.utime(desktop_dir, None)",
    "_create_desktop_icons(package, repaired, reporter)",
  ]) {
    assert.ok(finalizer.includes(token), `ezhou-package-finalize missing ${token}`);
  }

  const favorites = read("overlay/includes.chroot/usr/local/bin/ezhou-sync-favorites");
  assert.doesNotMatch(favorites, /try-restart[\s\S]{0,40}plasma-plasmashell\.service/);
  assert.match(favorites, /def _refresh_launcher_after_install/);
  assert.match(favorites, /kbuildsycoca6/);
});
