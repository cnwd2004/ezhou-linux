import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const desktopDir = path.join(rootDir, "desktop/ezhou-ai");
const cargo = fs.readFileSync(path.join(desktopDir, "Cargo.toml"), "utf8");
const mainRs = fs.readFileSync(path.join(desktopDir, "src/main.rs"), "utf8");
const winitDir = path.join(desktopDir, "vendor/winit");
const winitEventProcessor = fs.readFileSync(
  path.join(
    winitDir,
    "src/platform_impl/linux/x11/event_processor.rs",
  ),
  "utf8",
);
const winitIme = fs.readFileSync(
  path.join(winitDir, "src/platform_impl/linux/x11/ime/mod.rs"),
  "utf8",
);

function composerSource() {
  const start = mainRs.indexOf("fn composer(");
  assert.notEqual(start, -1, "main.rs must define the composer");
  // The function ends right before the next top-level `fn `.
  const end = mainRs.indexOf("\n    fn ", start + 1);
  return mainRs.slice(start, end < 0 ? undefined : end);
}

test("AI desktop pins the IME-fixed egui and keeps the r31 OpenGL renderer", () => {
  assert.match(
    cargo,
    /eframe\s*=\s*\{\s*version\s*=\s*"=0\.38\.1"/s,
    "eframe 0.38.1 carries the rewritten IME handling",
  );
  const eframe = cargo.match(/eframe\s*=\s*\{[^}]*\}/s)?.[0] || "";
  assert.match(eframe, /"glow"/, "keep the glow/OpenGL renderer used by r31");
  assert.doesNotMatch(
    eframe,
    /"wgpu"/,
    "do not switch to wgpu in VirtualBox software rendering",
  );
  assert.match(eframe, /"x11"/);
  assert.match(eframe, /default-features\s*=\s*false/);
});

test("vendored winit restores XIC focus after replacing the XIM context", () => {
  assert.match(
    cargo,
    /\[patch\.crates-io\][\s\S]*?winit\s*=\s*\{\s*path\s*=\s*"vendor\/winit"\s*\}/,
  );
  assert.equal(
    fs
      .readFileSync(path.join(winitDir, "Cargo.toml"), "utf8")
      .match(/^version = "([^"]+)"/m)[1],
    "0.30.13",
  );
  assert.match(
    winitIme,
    /pub fn set_ime_allowed\([\s\S]*?\)\s*->\s*Result<bool, ImeContextCreationError>/,
  );
  assert.match(winitEventProcessor, /let mut ime_focus = None;/);
  assert.match(
    winitEventProcessor,
    /if self\.active_window == Some\(window_id as xproto::Window\)/,
  );
  assert.match(
    winitEventProcessor,
    /let _ = ime\.get_mut\(\)\.focus\(window_id\);/,
    "the active window's replacement XIC must receive XSetICFocus",
  );
  // The focus transfer must happen after the whole batch, not for an
  // intermediate context that will be immediately replaced.
  assert.ok(
    winitEventProcessor.indexOf("ime_focus, window_target.ime.as_mut()") >
      winitEventProcessor.indexOf("while let Ok(request) = self.ime_receiver.try_recv()"),
  );
});

test("composer keeps long text editing and moves thinking status above the input", () => {
  const composer = composerSource();
  assert.match(
    mainRs,
    /const MAX_INPUT_CHARS: usize = 16_000;/,
    "long chores must not hit a short implicit limit",
  );
  assert.match(composer, /composer_text_edit\(&mut self\.input/);
  assert.match(
    mainRs,
    /fn composer_text_edit\([\s\S]*?\.char_limit\(MAX_INPUT_CHARS\)/,
  );
  assert.doesNotMatch(
    composer,
    /add_enabled\(!self\.busy,\s*edit\)/,
    "disabling the editor during a turn reset the XIM context in r31",
  );
  assert.match(
    composer,
    /composer_response = Some\(ui\.add\(edit\)\)/,
    "the editor must stay enabled while the model is thinking",
  );

  const status = composer.indexOf("RichText::new(&self.status)");
  const edit = composer.indexOf("composer_text_edit(&mut self.input");
  const send = composer.indexOf("egui::Button::new(\"发送\")");
  assert.ok(status > 0 && edit > 0 && send > 0, "composer layout markers present");
  assert.ok(
    status < edit && edit < send,
    "status is a row above the editor; send button is its own column",
  );
  assert.match(
    composer,
    /if self\.busy \{\s*ui\.spinner\(\);\s*\}/,
    "thinking state is shown with a progress indicator in its own status row",
  );
});

test("IME works even when the session did not export XMODIFIERS", () => {
  assert.match(
    mainRs,
    /env::var_os\("XMODIFIERS"\)\.is_none\(\)[\s\S]*?set_var\("XMODIFIERS",\s*"@im=fcitx"\)/,
  );
  assert.match(mainRs, /ensure_linux_input_method_env\(\);/);
  assert.match(
    mainRs,
    /focus_composer: true/,
    "the composer receives keyboard focus when the window opens",
  );
});

test("AI replies stream into one growing message instead of waiting for the whole reply", () => {
  assert.match(
    mainRs,
    /"assistant_partial"\s*=>\s*\{[\s\S]*?self\.messages\.last_mut\(\)[\s\S]*?text\.push_str\(delta\)/,
    "delta chunks must append to the partial message, not create one bubble per token",
  );
  assert.match(mainRs, /"delta"\)\.and_then\(Value::as_str\)/);
  assert.doesNotMatch(
    mainRs,
    /模型思考：/,
    "streamed text is shown as the answer being generated rather than a tiny thinking label",
  );
  assert.match(mainRs, /正在生成/);
  assert.doesNotMatch(
    mainRs,
    /format!\("模型思考：\{\}"[\s\S]*?truncate_text\(text, 1200\)/,
  );

  const backend = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/bin/ezhou-ai",
    ),
    "utf8",
  );
  assert.match(backend, /def _chat_request_stream\(/);
  assert.match(backend, /"stream": True/);
  assert.match(backend, /data:\[?\s*|startswith\("data:"\)/);
  assert.match(backend, /\[DONE\]/);
  assert.match(backend, /"delta": text/);
  assert.match(backend, /_emit\(\{"type": "assistant_partial", "delta": text\}\)/);
  assert.match(
    backend,
    /message = _chat_request_stream\(url, messages, config, on_delta\)/,
  );
  // Non-SSE JSON (used by simple OpenAI-compatible servers and test stubs)
  // must still be accepted.
  assert.match(backend, /if "text\/event-stream" not in content_type:/);
});

test("CPU-only VMs get sensible local model defaults and thread pinning", () => {
  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  assert.match(
    backend,
    /threads = int\(config\.get\("threads"\) or max\(1, min\(os\.cpu_count\(\) or 2, 8\)\)\)/,
  );
  assert.match(backend, /"--threads",\s*str\(threads\),\s*"--threads-batch",\s*str\(threads\),/);
  assert.match(backend, /4GB 内存\/CPU 虚拟机首选/);
  assert.match(backend, /8GB 以上内存推荐/);
  assert.match(backend, /16GB 以上内存推荐/);
  assert.match(mainRs, /fn total_memory_mb\(\) -> Option<u64>/);
  assert.match(mainRs, /if memory_mb < 6144 \{/);
  assert.match(mainRs, /CPU 虚拟机建议选择 Qwen2\.5 0\.5B/);
});

test("live lock screen pre-fills the default password and installed systems stay stock", () => {
  const overlay = path.join(rootDir, "overlay");
  const hook = fs.readFileSync(
    path.join(overlay, "hooks/normal/0185-ezhou-live-lockscreen.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /\/usr\/share\/ezhou\/live/);
  assert.match(hook, /MainBlock-prefilled\.qml/);
  assert.match(hook, /MainBlock\.qml passwordBox anchor/);
  assert.match(hook, /ezhou-live-prefilled-password/);
  assert.match(hook, /text = "ezhou"; PasswordSync\.password = "ezhou";/);
  // Never patch the system QML in place: the live-only service copies the
  // variant into the RAM overlay at boot instead.
  assert.doesNotMatch(hook, /MainBlock\.qml"\s*$/m);
  assert.match(hook, /target\.write_text\(text, encoding="utf-8"\)/);
  assert.doesNotMatch(hook, /source\.write_text\(/);
  assert.match(hook, /sys\.argv\[2\]/);

  const service = fs.readFileSync(
    path.join(overlay, "includes.chroot/etc/systemd/system/ezhou-live-lockscreen.service"),
    "utf8",
  );
  assert.match(service, /^ConditionPathExists=\/run\/live\/overlay$/m);
  assert.match(service, /ExecStart=\/usr\/local\/libexec\/ezhou-live-lockscreen/);
  assert.match(service, /^Before=display-manager\.service sddm\.service$/m);

  const script = fs.readFileSync(
    path.join(overlay, "includes.chroot/usr/local/libexec/ezhou-live-lockscreen"),
    "utf8",
  );
  assert.match(script, /\[ -d \/run\/live\/overlay \] \|\| exit 0/);
  assert.match(script, /\[ -e \/run\/live\/medium \] \|\| exit 0/);
  assert.match(script, /cp -f "\$SOURCE" "\$LOCK_DIR\/MainBlock\.qml"/);

  const userHook = fs.readFileSync(
    path.join(overlay, "hooks/normal/0060-ezhou-user.hook.chroot"),
    "utf8",
  );
  assert.match(userHook, /chpasswd/);
  assert.match(userHook, /"ezhou"/);

  const calamares = fs.readFileSync(
    path.join(overlay, "includes.chroot/etc/calamares/modules/shellprocess.conf"),
    "utf8",
  );
  assert.match(calamares, /rm -f \/etc\/ezhou\/live-lock-password/);
  assert.match(calamares, /rm -rf \/usr\/share\/ezhou\/live/);
  assert.match(calamares, /rm -f \/etc\/systemd\/system\/ezhou-live-lockscreen\.service/);
});

test("live memory tuning gives zram swap and a bigger overlay only on the live ISO", () => {
  const overlay = path.join(rootDir, "overlay");
  const script = fs.readFileSync(
    path.join(overlay, "includes.chroot/usr/local/libexec/ezhou-live-memory"),
    "utf8",
  );
  assert.match(script, /\[ -d \/run\/live\/overlay \] \|\| exit 0/);
  assert.match(script, /modprobe zram num_devices=1/);
  assert.match(script, /zramctl --find --size "\$zram_bytes" --algorithm zstd/);
  assert.match(script, /swapon -p 100 "\$dev"/);
  assert.match(script, /overlay_kb=\$\(\( mem_kb \* 80 \/ 100 \)\)/);
  assert.match(script, /mount -o remount,size=\$\{overlay_kb\}k \/run\/live\/overlay/);
  assert.match(script, /if \[ -n "\$current_kb" \] && \[ "\$current_kb" -gt "\$overlay_kb" \]; then/);
  const unit = fs.readFileSync(
    path.join(overlay, "includes.chroot/etc/systemd/system/ezhou-live-memory.service"),
    "utf8",
  );
  assert.match(unit, /^ConditionPathExists=\/run\/live\/overlay$/m);
  assert.match(unit, /^ExecStart=\/usr\/local\/libexec\/ezhou-live-memory$/m);
  assert.match(unit, /^Before=display-manager\.service sddm\.service/m);
  assert.match(unit, /^WantedBy=multi-user\.target$/m);
});
