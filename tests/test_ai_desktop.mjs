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
