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

test("r43: composer keeps long text editing; send arrow follows input and Enter sends", () => {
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

  const edit = composer.indexOf("composer_text_edit(&mut self.input");
  const send = composer.indexOf('RichText::new("↑")');
  assert.ok(edit > 0 && send > 0, "composer layout markers present");
  assert.ok(edit < send, "the send arrow is rendered after the input box");
  assert.equal(
    composer.indexOf("RichText::new(&self.status)"),
    -1,
    "the erroneous thinking/status row above the input must be gone",
  );
  assert.doesNotMatch(composer, /ui\.spinner\(\)/, "no spinner above the input box");
  assert.match(composer, /\.show_separator_line\(false\)/, "no separator line above the input box");
  assert.match(
    composer,
    /ui\.horizontal\(\|ui\| \{\s*let edit = composer_text_edit[\s\S]*?RichText::new\("↑"\)/,
    "the circular send arrow shares the input row immediately after the TextEdit",
  );
  assert.match(
    composer,
    /composer_focused[\s\S]*?consume_key\(egui::Modifiers::NONE, egui::Key::Enter\)/,
    "plain Enter sends; Shift+Enter still reaches the multiline editor as a newline",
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
    /threads = int\(config\.get\("threads"\) or max\(1, min\(cores, 8\)\)\)/,
  );
  assert.match(backend, /"--threads",\s*str\(threads\),\s*"--threads-batch",\s*str\(threads\),/);
  const catalog = JSON.parse(fs.readFileSync(path.join(rootDir, "models/catalog.json"), "utf8"));
  const labels = Object.values(catalog.models).map((model) => model.label).join("\n");
  assert.match(labels, /Qwen2\.5 0\.5B/);
  assert.match(labels, /Qwen2\.5 1\.5B/);
  assert.match(labels, /Qwen2\.5 3B/);
  assert.doesNotMatch(backend, /"qwen2\.5-0\.5b": \{/, "no hard-coded model catalog remains in the app");
  assert.match(mainRs, /fn total_memory_mb\(\) -> Option<u64>/);
  assert.match(mainRs, /if memory_mb < 6144 \{/);
  assert.match(mainRs, /列表已按本机硬件标注适配程度/);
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
  assert.doesNotMatch(hook, /text = "ezhou";/);
  assert.doesNotMatch(hook, /PasswordSync\.password = "ezhou"/);
  assert.match(hook, /输入后按 Enter/);
  assert.match(hook, /LockScreenUi-live\.qml/);
  assert.match(hook, /ezhou-live-single-user/);
  assert.match(hook, /if \(lockScreenUiVisible\)/);
  assert.match(hook, /root\.notification = ""/);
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
  assert.match(script, /SOURCE_UI=\/usr\/share\/ezhou\/live\/LockScreenUi-live\.qml/);
  assert.match(script, /cp -f "\$SOURCE_UI" "\$LOCK_DIR\/LockScreenUi\.qml"/);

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

test("r35 UI: white default theme, minimal header, hidden memory, settings window and softer chat", () => {
  assert.match(mainRs, /fn load_saved_theme\(\) -> AppTheme \{[\s\S]*?unwrap_or\(AppTheme::Dawn\)/, "white theme is the default");
  assert.match(mainRs, /AppTheme::Dawn => Palette \{\s*bg: c\(244, 246, 249\),\s*panel: c\(255, 255, 255\),/);
  assert.doesNotMatch(mainRs, /egui::ComboBox::from_id_salt\("ezhou-theme-picker"\)/, "theme choice lives in the Settings window, not the header");
  assert.match(mainRs, /fn settings_window\(&mut self, ctx: &egui::Context\)/);
  assert.match(mainRs, /fn sidebar\(&mut self, ui: &mut egui::Ui\)/);
  assert.match(mainRs, /fn top_bar\(&mut self, ui: &mut egui::Ui\)/);
  assert.match(mainRs, /"＋  新建对话"/);
  assert.match(mainRs, /hint_text\("搜索对话"\)/);
  assert.match(mainRs, /for group in \["今天", "更早"\] \{/);
  assert.match(mainRs, /RichText::new\("设置"\)\.size\(12\.0\)/);
  assert.match(mainRs, /RichText::new\("知识库"\)\.size\(12\.0\)/);
  assert.match(mainRs, /if open_settings \{\s*self\.show_settings = true;/);
  assert.match(mainRs, /fn save_theme\(theme: AppTheme\)/);
  assert.match(mainRs, /fn ui_config_path\(\) -> PathBuf[\s\S]*?\.join\("ui\.json"\)/);
  assert.match(mainRs, /fn load_saved_theme\(\) -> AppTheme \{[\s\S]*?\.unwrap_or\(AppTheme::Dawn\)/);
  assert.match(mainRs, /self\.theme = theme;\s*apply_theme\(&self\.ctx, theme\);\s*save_theme\(theme\);/);
  assert.doesNotMatch(mainRs, /show_memory/);
  assert.doesNotMatch(mainRs, /"记忆与学习"/);
  assert.doesNotMatch(mainRs, /本地学习已开启/);
  assert.doesNotMatch(mainRs, /set_usage_insights/);
  assert.doesNotMatch(mainRs, /fn memory_window/);
  assert.doesNotMatch(mainRs, /usage_insights:/);
  assert.match(mainRs, /"模型管理"/);
  assert.doesNotMatch(mainRs, /RichText::new\("模型管理"\)\.size\(18\.0\)/, "window title is the only 模型管理 label (no duplicate inner heading)");
  assert.match(mainRs, /"最新发现"/);
  assert.match(mainRs, /"· 自动发现 \{\} 个最新模型"/);
  // The model window title bar already says 模型管理; no second in-content heading.
  assert.doesNotMatch(mainRs, /RichText::new\("模型管理"\)\.size\(18\.0\)/);
  assert.match(mainRs, /"新建对话"/);
  assert.doesNotMatch(mainRs, /"清空对话"/);
  // Copy / cut / paste support: editable selectable message text plus a copy affordance.
  // Borderless copy button helper + user avatar.
  assert.match(mainRs, /fn copy_button\(ui: &mut egui::Ui, text: &str, p: &Palette\)[\s\S]*?\.frame\(false\)/);
  assert.match(mainRs, /fn copy_button\(ui: &mut egui::Ui, text: &str, p: &Palette\)[\s\S]*?copy_text\(text\.to_owned\(\)\)/);
  assert.match(mainRs, /fn load_user_avatar_rgba\(\) -> \(Vec<u8>, u32, u32\)/);
  assert.match(mainRs, /branding\/generated\/user-avatar\.png/);
  assert.match(mainRs, /SizedTexture::new\(\s*avatar\.id\(\),/);
  assert.equal((mainRs.match(/egui::TextEdit::multiline\(text\)/g) || []).length, 2, "user + assistant text are editable TextEdits");
  assert.match(mainRs, /style\.interaction\.selectable_labels = true/);
  // Doubao-style AI replies are borderless; user prompts stay rounded bubbles.
  const renderStart = mainRs.indexOf("fn render_message(\n    ui: &mut egui::Ui,");
  const assistant = mainRs.slice(mainRs.indexOf("UiMessage::Assistant(text) =>", renderStart), mainRs.indexOf("UiMessage::AssistantPartial(text) =>", renderStart));
  assert.doesNotMatch(
    assistant,
    /egui::Frame::new\(\)\s*\.fill\(p\.panel\)/,
    "AI replies must not be wrapped in a filled card",
  );
  assert.doesNotMatch(assistant, /\.stroke\(egui::Stroke::new\(1\.0, p\.border\)\)/);
  assert.match(assistant, /ui\.add\(egui::Image::new\(logo_texture\(logo, 30\.0\)\)\)/);
  assert.match(assistant, /copy_button\(ui, text\.as_str\(\), p\)/);
  const user = mainRs.slice(mainRs.indexOf("UiMessage::User(text) =>", renderStart), mainRs.indexOf("UiMessage::Assistant(text) =>", renderStart));
  assert.match(user, /\.fill\(p\.user_bubble\)/);
  assert.doesNotMatch(user, /\.stroke\(/);
  assert.match(user, /SizedTexture::new\(\s*avatar\.id\(\),/);
  // Theme self-test still checks contrast and application; runs from --self-test.
  assert.match(mainRs, /fn contrast_ratio\(a: Color32, b: Color32\) -> f32/);
  assert.match(mainRs, /fn theme_self_test\(\) -> Result<\(\), String>/);
  assert.match(mainRs, /themes=4 contrast=ok/);
  assert.match(mainRs, /const WELCOME_TASKS: \[&str; 4\]/);
  assert.match(mainRs, /fn render_model_card\(/);
  // Simplified welcome: no long explanatory paragraphs or duplicate theme/model chips.
  assert.doesNotMatch(mainRs, /可以让我：打开浏览器/);
  assert.doesNotMatch(mainRs, /所有对话、附件和模型都在本机处理/);
  assert.match(mainRs, /fn render_message\(\s*ui: &mut egui::Ui,\s*logo: &egui::TextureHandle,\s*avatar: &egui::TextureHandle,\s*message: &mut UiMessage,\s*p: &Palette,\s*\) -> bool/);
});

test("r35: conversations are persisted, listed and restored with their own model context", () => {
  assert.match(mainRs, /struct Conversation \{[\s\S]*?messages: Vec<UiMessage>/);
  assert.match(mainRs, /fn conversations_path\(\) -> PathBuf[\s\S]*?\.join\("conversations\.json"\)/);
  assert.match(mainRs, /fn load_conversations\(\) -> Vec<Conversation>/);
  assert.match(mainRs, /fn save_conversations\(conversations: &\[Conversation\]\)/);
  assert.match(mainRs, /fn message_to_json\(message: &UiMessage\) -> Value/);
  assert.match(mainRs, /fn message_from_json\(value: &Value\) -> Option<UiMessage>/);
  assert.match(mainRs, /fn persist_conversations\(&mut self\)/);
  assert.match(mainRs, /fn start_new_conversation\(&mut self\)/);
  assert.match(mainRs, /fn switch_conversation\(&mut self, id: &str\)/);
  assert.match(mainRs, /fn sidebar\(&mut self, ui: &mut egui::Ui\)/);
  assert.match(mainRs, /self\.history_filter/);
  assert.match(mainRs, /fn context_messages\(&self\) -> Vec<Value>/);
  assert.match(mainRs, /json!\(\{"type": "load", "messages": context\}\)/);
  assert.match(mainRs, /json!\(\{"type": "load", "messages": messages\}\)/);
  assert.match(mainRs, /"turn_end" => \{[\s\S]*?self\.persist_conversations\(\);/);
  assert.match(mainRs, /sort_by\(\|a, b\| b\.updated_at\.cmp\(&a\.updated_at\)\)/);
  const send = mainRs.slice(mainRs.indexOf("fn send_user_message(&mut self) -> bool {"), mainRs.indexOf("fn handle_model_action(&mut self, action: ModelAction) {"));
  assert.match(send, /let title = title_from_prompt\(&text\);/);
  assert.match(send, /self\.persist_conversations\(\);/);
  // New conversation resets the bridge context; switching sends the full stored history.
  assert.match(mainRs, /self\.send_bridge\(json!\(\{"type": "reset"\}\)\)/);
  // Title and message count shown in the history window.
  assert.match(mainRs, /"\{\} 条消息 · \{\}"/);

  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  assert.match(backend, /if kind == "load":/);
  assert.match(backend, /history = history\[-60:\]/);
  assert.match(backend, /messages = \[\{"role": "system", "content": _system_prompt\(config\)\}\] \+ history/);
  assert.match(backend, /_emit\(\{"type": "history_loaded", "count": len\(history\)\}\)/);
});

test("r35: model catalog is fetched remotely, validated, versioned and cached for offline use", () => {
  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  assert.doesNotMatch(backend, /"qwen2\.5-0\.5b": \{/, "the hard-coded model list is gone");
  assert.match(backend, /def _sync_catalog\(config: dict \| None = None, force: bool = False\) -> dict/);
  assert.match(backend, /def _fetch_catalog_payload\(url: str, timeout: float = 8\.0\)/);
  assert.match(backend, /def _normalize_catalog\(payload\) -> tuple\[dict, list\[str\]\]:/);
  assert.match(backend, /def _load_catalog_cache\(\) -> bool/);
  assert.match(backend, /def _bootstrap_catalog\(\) -> None/);
  assert.match(backend, /api\.github\.com\/repos\/cnwd2004\/ezhou-linux\/contents\/models\/catalog\.json\?ref=r40/);
  assert.match(backend, /CATALOG_TTL_SECONDS = 6 \* 3600/);
  assert.match(backend, /models_parser\.add_argument\("--refresh"/);
  assert.match(backend, /models_parser\.add_argument\("--offline"/);
  assert.match(backend, /"catalog": catalog,/);
  assert.match(backend, /if not offline and \(refresh or not MODEL_CATALOG\):\s*\n\s*_sync_catalog\(config, force=refresh or not MODEL_CATALOG\)/);
  assert.match(backend, /def _load_seed_catalog\(\) -> bool/);
  assert.match(backend, /HARDWARE_TTL_SECONDS = 24 \* 3600/);
  assert.match(mainRs, /fn fetch_models\(&mut self, force: bool\)/);
  assert.match(mainRs, /if force \{\s*args\.push\("--refresh"\);\s*\}/);
  assert.match(mainRs, /args\.push\("--offline"\);/);
  assert.match(mainRs, /fn refresh_catalog\(&mut self\)/);
  assert.match(mainRs, /ModelAction::Refresh => self\.refresh_catalog\(\)/);
  assert.match(mainRs, /fn parse_catalog\(value: &Value\) -> CatalogInfo/);
  assert.match(mainRs, /self\.catalog\.version/);
  assert.match(mainRs, /discovered: u64,/);
  assert.match(mainRs, /"检查更新"/);
  assert.match(mainRs, /"发现新版本"/);

  const catalog = JSON.parse(fs.readFileSync(path.join(rootDir, "models/catalog.json"), "utf8"));
  assert.equal(catalog.schema, 1);
  assert.ok(catalog.version && catalog.updated);
  assert.ok(Object.keys(catalog.models).length >= 3);
  for (const model of Object.values(catalog.models)) {
    assert.match(model.sha256, /^[0-9a-f]{64}$/);
    assert.ok(model.size > 0 && model.repo && model.file && model.version && model.min_ram_mb > 0);
    assert.ok(["chat", "reasoning", "office", "image", "video"].includes(model.category), "curated entries carry a task category");
  }
});

test("r34 UI: model download manager shows recommendations, progress, speed and controls", () => {
  assert.match(mainRs, /struct DownloadInfo \{[\s\S]*?status: String,[\s\S]*?downloaded: u64,[\s\S]*?total: u64,[\s\S]*?percent: f64,[\s\S]*?speed_bps: f64,[\s\S]*?eta_seconds: Option<f64>/);
  assert.match(mainRs, /fn parse_download\(value: &Value\) -> DownloadInfo/);
  assert.match(mainRs, /fn parse_hardware\(value: &Value\) -> HardwareInfo/);
  assert.match(mainRs, /min_ram_mb: u64,[\s\S]*?recommended_ram_mb: u64,[\s\S]*?min_vram_mb: u64,[\s\S]*?rec_level: String/);
  assert.match(mainRs, /let rec = value\.get\("recommendation"\)/);
  assert.match(mainRs, /egui::ProgressBar::new\(frac as f32\)[\s\S]*?\.text\(RichText::new\(bar_text\)/);
  assert.match(mainRs, /format!\(\s*"\{:\.1\}% · \{\} \/ \{\}",/);
  assert.match(mainRs, /"已下载 \{\} \/ \{\} · 当前速度 \{\}\/s · 预计剩余 \{\}"/);
  assert.match(mainRs, /fn human_eta\(seconds: Option<f64>\) -> String/);
  assert.match(mainRs, /"硬件要求：内存 ≥ \{:\.1\} GB（推荐 \{:\.1\} GB）· 显存 ≥ \{\} MB · 文件大小 \{\}"/);
  assert.match(mainRs, /"本机适配：\{\} — \{\}"/);
  assert.match(mainRs, /draw_chip\(ui, &model\.rec_label, rec_color, p\.accent_soft\)/);
  // Pause / resume / cancel actions in the UI and in the backend dispatcher.
  assert.match(mainRs, /ModelAction::Pause\(name\) => self\.pause_download\(name\)/);
  assert.match(mainRs, /ModelAction::Cancel\(name\) => self\.cancel_download\(name\)/);
  assert.match(mainRs, /if ui\.button\("暂停"\)\.clicked\(\)/);
  assert.match(mainRs, /accent_button\(ui, "继续下载", p\)\.clicked\(\)/);
  assert.match(mainRs, /if ui\.button\("取消"\)\.clicked\(\)/);
  assert.match(mainRs, /args\(\["download-pause", name\.as_str\(\)\]\)/);
  assert.match(mainRs, /args\(\["download-cancel", name\.as_str\(\)\]\)/);
  assert.match(mainRs, /args\(\["download-status", "--json"\]\)/);
  assert.match(mainRs, /TaskEvent::DownloadProgress\(map\)/);
  assert.match(mainRs, /self\.poll_download_progress\(\)/);
  assert.match(mainRs, /downloading: HashSet<String>/);

  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  assert.match(backend, /def detect_hardware\(config: dict \| None = None, refresh: bool = False\)/);
  assert.match(backend, /def model_recommendation\(/);
  assert.match(backend, /engine: dict \| None = None,/);
  assert.match(backend, /"recommendation": recommendation,/);
  assert.match(backend, /"download": model_download_status\(name\),/);
  assert.match(backend, /def _download_worker\(name: str, force: bool = False, config: dict \| None = None\)/);
  assert.match(backend, /headers\["Range"\] = f"bytes=\{offset\}-"/);
  assert.match(backend, /def _download_mirrors\(config: dict \| None = None\)/);
  assert.match(backend, /candidates = \["https:\/\/modelscope\.cn", "https:\/\/hf-mirror\.com", "https:\/\/huggingface\.co"\]/);
  assert.match(backend, /if "modelscope" in base and entry\.get\("catalog_source"\) != "live":/);
  assert.match(backend, /url = f"\{base\}\/models\/\{entry\['repo'\]\}\/resolve\/master\/\{entry\['file'\]\}"/);
  assert.match(backend, /def download-status|if args\.command == "download-status":/);
  assert.match(backend, /EZHOU_AI_BACKEND/);
  assert.match(backend, /def _vulkan_probe\(\) -> dict/);
  assert.match(backend, /--n-gpu-layers/);
});

test("r34: GPU runtime, hardware packages and install hook are wired into the image", () => {
  const packages = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0001-ezhou-packages.hook.chroot"),
    "utf8",
  );
  for (const name of ["libvulkan1", "mesa-vulkan-drivers", "vulkan-tools", "tesseract-ocr", "tesseract-ocr-chi-sim"]) {
    assert.match(packages, new RegExp(`(^|\\s)${name}(\\s|\\\\|$)`, "m"));
  }
  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0170-ezhou-local-ai.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /llama-\$\{LLAMA_VERSION\}-bin-ubuntu-vulkan-x64\.tar\.gz/);
  assert.match(hook, /cf3808175fe69d93f2b5283a9585638603cb61a7b4e6bb7e03fc2f8994ebddd5/);
  assert.match(hook, /VULKAN_DEST=\/usr\/local\/lib\/ezhou-ai\/llama-vulkan/);
  assert.match(hook, /ezhou-ai hardware --json >\/dev\/null/);
  assert.match(hook, /if ! install_runtime "llama-\$\{LLAMA_VERSION\}-bin-ubuntu-vulkan-x64\.tar\.gz"[\s\S]*?rm -rf "\$VULKAN_DEST"/);
  const verify = fs.readFileSync(path.join(rootDir, "verify.sh"), "utf8");
  assert.match(verify, /usr\/local\/lib\/ezhou-ai\/llama-vulkan\/llama-server/);
  assert.match(verify, /usr\/bin\/tesseract/);
  assert.match(verify, /grep -Fq 'detect_hardware'/);
});

test("r34: attachments, MCP and long-term memory are wired through the bridge and UI", () => {
  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  // MCP client over stdio.
  assert.match(backend, /class _McpServer/);
  assert.match(backend, /def init_mcp\(\) -> None/);
  assert.match(backend, /def _shutdown_mcp\(\) -> None/);
  assert.match(backend, /"method": method/);
  assert.match(backend, /"tools\/call"/);
  assert.match(backend, /"tools\/list"/);
  assert.match(backend, /f"mcp__\{server_name\}__\{tool_name\}"/);
  assert.match(backend, /mcpServers/);
  assert.match(backend, /def _active_tools\(\) -> list:\n    return TOOLS \+ _MCP_TOOLS/);
  assert.equal((backend.match(/"tools": _active_tools\(\),/g) || []).length, 2);
  assert.match(backend, /call\["name"\]\.startswith\("mcp__"\)/, "MCP calls require confirmation");
  assert.match(backend, /sub\.add_parser\("mcp", help="列出已配置的 MCP 服务及其工具"\)/);

  // Attachment extraction for documents, spreadsheets, text and images.
  assert.match(backend, /def extract_file\(path: Path, max_chars: int = 12000\) -> dict/);
  assert.match(backend, /def _ocr_image\(path: Path\) -> tuple\[str, str\]/);
  assert.match(backend, /def _image_dimensions\(data: bytes\)/);
  assert.match(backend, /def _docx_text\(path: Path\) -> str/);
  assert.match(backend, /def _xlsx_text\(path: Path\) -> str/);
  assert.match(backend, /shutil\.which\("pdftotext"\)/);
  assert.match(backend, /shutil\.which\("tesseract"\)/);
  assert.match(backend, /"chi_sim\+eng", "eng"/);
  assert.match(backend, /sub\.add_parser\("extract", help="解析图片\/文档为文本（桌面附件使用）"\)/);
  assert.match(backend, /attachments = data\.get\("attachments"\) or \[\]/);
  assert.match(backend, /blocks\.append\(header \+ "\\n" \+ body\)/);

  // Long-term memory + habit analysis.
  assert.match(backend, /def _add_memory\(/);
  assert.match(backend, /def _memory_relevant\(profile: dict, query: str, limit: int = 4\)/);
  assert.match(backend, /def _derive_memories\(prompt: str\) -> list\[str\]/);
  assert.match(backend, /def _analyze_profile\(profile: dict\) -> dict/);
  assert.match(backend, /"name": "save_memory",/);
  assert.match(backend, /"name": "recall_memories",/);
  assert.match(backend, /def _tool_save_memory\(args: dict, ctx: dict\) -> str/);
  assert.match(backend, /def _tool_recall_memories\(args: dict, ctx: dict\) -> str/);
  assert.match(backend, /_MEMORY_PATTERNS = \(/);
  assert.match(backend, /profile\["analysis"\] = _analyze_profile\(profile\)/);
  assert.match(backend, /sub\.add_parser\("memory", help="管理本地长期记忆/);
  assert.match(backend, /if kind == "set_learning":/);
  assert.match(backend, /if kind == "set_usage_insights":/);
  assert.match(backend, /if kind == "forget_memory":/);
  assert.match(backend, /if kind == "memory":/);
  // r35: memory/learning runs in the background automatically; no user-facing
  // settings. Aggregated app-usage counts are on by default (config can still
  // disable them for administrators) and only counts are ever read.
  assert.match(backend, /"usage_insights": True,/);
  assert.match(backend, /if config\.get\("usage_insights", True\):/);
  assert.match(backend, /"upload": False/);

  // Desktop glue.
  assert.match(mainRs, /fn add_attachment_path\(&mut self, raw_path: String\)/);
  assert.match(mainRs, /args\(\["extract", raw_path\.as_str\(\), "--json"\]\)/);
  assert.match(mainRs, /input\s*\.raw\s*\.dropped_files/);
  assert.match(mainRs, /TaskEvent::AttachmentLoaded \{/);
  assert.match(mainRs, /"添加附件"/);
  assert.match(mainRs, /"解析并添加"/);
  assert.match(mainRs, /"添加附件"/);
  assert.match(mainRs, /"attachments": attachment_paths/);
  // r35: every memory/setting entry point was removed from the main window.
  assert.doesNotMatch(mainRs, /"记忆与学习"/);
  assert.doesNotMatch(mainRs, /fn memory_window/);
  assert.doesNotMatch(mainRs, /set_usage_insights/);
  assert.doesNotMatch(mainRs, /set_learning/);
  assert.match(mainRs, /"save_memory" => "记住长期记忆"/);
  assert.match(mainRs, /"recall_memories" => "回忆长期记忆"/);
});

test("r35: logo preserves its portrait aspect ratio instead of being stretched to square", () => {
  assert.match(mainRs, /fn logo_size_for_height\(native: \[usize; 2\], height: f32\) -> egui::Vec2/);
  assert.match(mainRs, /fn logo_texture\(logo: &egui::TextureHandle, height: f32\) -> egui::load::SizedTexture/);
  assert.match(mainRs, /let size = logo_size_for_height\(logo\.resolution\(\), height\);/);
  assert.equal((mainRs.match(/SizedTexture::new\(\s*logo\.id\(\)/g) || []).length, 1, "only the aspect-aware helper sizes the logo texture");
  assert.match(mainRs, /SizedTexture::new\(\s*avatar\.id\(\),/);
  for (const height of ["22.0", "30.0", "64.0"]) {
    assert.match(mainRs, new RegExp(`logo_texture\\([^)]*, ${height.replace(".", "\\.")}\\)`));
  }
  assert.doesNotMatch(mainRs, /SizedTexture::new\(\s*(?:self\.)?logo\.id\(\),\s*egui::vec2\([^)]*\)\s*\)/);
});

test("r35: knowledge base is wired into sidebar, CLI and the system prompt", () => {
  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  assert.match(backend, /KNOWLEDGE_CHUNK_CHARS = 700/);
  assert.match(backend, /def knowledge_add\(path_like\) -> dict:/);
  assert.match(backend, /def knowledge_search\(query: str, limit: int = 4\) -> list\[dict\]:/);
  assert.match(backend, /def knowledge_context\(query: str, limit: int = 3, max_total_chars: int = 2400\) -> str:/);
  assert.match(backend, /def _cmd_knowledge\(args\) -> int:/);
  assert.match(backend, /knowledge_parser = sub\.add_parser\("knowledge"/);
  assert.match(backend, /if args\.command == "knowledge":\n        return _cmd_knowledge\(args\)/);
  assert.match(backend, /knowledge = knowledge_context\(query\)[\s\S]*?prompt \+= "\\n" \+ knowledge/);
  assert.match(backend, /"本地知识库摘录（来自用户之前添加到本机的资料，仅供回答时参考）："/);
  assert.match(backend, /if user_prompt:\n        messages\[0\] = \{"role": "system", "content": _system_prompt\(config, user_prompt\)\}/);
  assert.match(backend, /"chunks": chunks,/);
  assert.match(mainRs, /fn knowledge_window\(&mut self, ctx: &egui::Context\)/);
  assert.match(mainRs, /fn refresh_knowledge\(&mut self\)/);
  assert.match(mainRs, /fn add_knowledge_path\(&mut self, raw: &str\)/);
  assert.match(mainRs, /fn remove_knowledge\(&mut self, id: &str\)/);
  assert.match(mainRs, /args\(\["knowledge", "list", "--json"\]\)/);
  assert.match(mainRs, /args\(\["knowledge", "add", path\.as_str\(\), "--json"\]\)/);
  assert.match(mainRs, /"加入知识库"/);
  assert.match(mainRs, /"已收录 \{\} 份资料"/);
  assert.match(mainRs, /TaskEvent::KnowledgeLoaded\(/);
  assert.match(mainRs, /TaskEvent::KnowledgeAdded\(/);
  assert.match(mainRs, /fn parse_knowledge\(value: &Value\) -> Option<KnowledgeItem>/);
});

test("r35: chat bubbles hug their content instead of being two rows tall", () => {
  const renderStart = mainRs.indexOf("fn render_message(\n    ui: &mut egui::Ui,");
  const end = mainRs.indexOf("fn parse_model(value: &Value)", renderStart);
  const render = mainRs.slice(renderStart, end);
  const edits = render.match(/egui::TextEdit::multiline\(text\)[\s\S]*?\.desired_width\([^)]*\)/g) || [];
  assert.equal(edits.length, 2, "user and assistant TextEdits present");
  for (const block of edits) {
    assert.match(block, /\.desired_rows\(1\)/, "multiline TextEdit defaults to 2 rows; pin to 1 so one-line messages are compact");
  }
  assert.match(render, /\.corner_radius\(14\)/);
});

test("r43: Doubao-style replies hug text; copy sits below the answer", () => {
  const renderStart = mainRs.indexOf("fn render_message(\n    ui: &mut egui::Ui,");
  const end = mainRs.indexOf("fn parse_model(value: &Value)", renderStart);
  const render = mainRs.slice(renderStart, end);

  assert.match(mainRs, /fn bubble_text_width\(ui: &egui::Ui, text: &str, max_width: f32, color: Color32\) -> f32/);
  assert.match(mainRs, /fonts\.layout\(text\.to_owned\(\), font_id, color, max_width\)/);
  assert.match(render, /let user_text_width =\s*bubble_text_width\(ui, text, max_text, p\.text\)/);
  assert.match(render, /\.desired_width\(user_text_width\)/);
  assert.doesNotMatch(render, /\.desired_width\(480\.0\)/, "short user prompts must not be stretched to 480 px");
  assert.match(render, /let text_width =\s*bubble_text_width\(ui, text, max_text, p\.text\)/);
  assert.match(render, /\.desired_width\(text_width\)/);
  assert.doesNotMatch(render, /ui\.set_width\(text_width \+ 10\.0\)/, "the bubble must not be forced to the chat column width");
  assert.doesNotMatch(render, /ui\.horizontal_top\(/, "horizontal_top allocates the whole remaining height and makes short replies a tall empty card");
  assert.match(render, /let content_width = \(text_width \+ 16\.0\)\.max\(72\.0\);/);
  assert.match(render, /ui\.allocate_ui_with_layout\(\s*egui::vec2\(content_width, 18\.0\)/);
  assert.match(render, /egui::Layout::left_to_right\(egui::Align::Center\)[\s\S]*?copy_button\(ui, text\.as_str\(\), p\)/);
  const partial = render.slice(
    render.indexOf("UiMessage::AssistantPartial(text) =>"),
    render.indexOf("UiMessage::Tool {", render.indexOf("UiMessage::AssistantPartial(text) =>")),
  );
  assert.match(partial, /bubble_text_width\(/);
  assert.doesNotMatch(partial, /ui\.horizontal_top\(/);
  assert.doesNotMatch(partial, /ui\.spinner\(\)/, "no spinner stays inside a streaming answer with text");
  assert.doesNotMatch(partial, /正在生成…/, "the answer text replaces the thinking indicator");
  assert.doesNotMatch(partial, /\.fill\(p\.panel\)/, "streaming answers are borderless too");
});

test("r43: thinking animation lives in the answer area and vanishes with the first text", () => {
  assert.match(mainRs, /fn thinking_indicator\(ui: &mut egui::Ui, logo: &egui::TextureHandle, p: &Palette\)/);
  assert.match(mainRs, /let waiting_for_first_token = self\.busy\s*&& match self\.messages\.last\(\)/);
  assert.match(
    mainRs,
    /Some\(UiMessage::User\(_\)\) \| Some\(UiMessage::Tool \{ \.\. \}\) => true,\s*Some\(UiMessage::AssistantPartial\(text\)\) => text\.trim\(\)\.is_empty\(\)/,
  );
  assert.match(mainRs, /if waiting_for_first_token \{\s*thinking_indicator\(ui, &logo, &p\);/);
  assert.match(mainRs, /ui\.painter\(\)\.circle_filled\(rect\.center\(\), 3\.5, color\)/);
  assert.match(mainRs, /request_repaint_after\(Duration::from_millis\(120\)\)/);
  const chatStart = mainRs.indexOf("fn chat_panel(&mut self, ui: &mut egui::Ui)");
  const chat = mainRs.slice(chatStart, mainRs.indexOf("fn composer(&mut self, ui: &mut egui::Ui)", chatStart));
  assert.match(chat, /thinking_indicator\(ui, &logo, &p\)/);
  assert.doesNotMatch(chat, /ui\.spinner\(\)/);
});

test("r42: copy button confirms success with a temporary status label", () => {
  assert.match(mainRs, /fn copy_button\(ui: &mut egui::Ui, text: &str, p: &Palette\)/);
  assert.match(mainRs, /let copied_until: f64 = ui[\s\S]*?get_temp::<f64>\(id\)/);
  assert.match(mainRs, /let label = if showing_confirmation \{ "已复制" \} else \{ "复制" \};/);
  assert.match(mainRs, /memory\.data\.insert_temp\(id, now \+ 1\.8\)/);
  assert.match(mainRs, /request_repaint_after\(Duration::from_millis\(100\)\)/);
  assert.match(mainRs, /ui\.ctx\(\)\.copy_text\(text\.to_owned\(\)\)/);
});

test("r35: attachment action lives in the composer, not the top bar", () => {
  const topStart = mainRs.indexOf("fn top_bar(&mut self, ui: &mut egui::Ui)");
  const topEnd = mainRs.indexOf("fn settings_window", topStart);
  const top = mainRs.slice(topStart, topEnd);
  assert.doesNotMatch(top, /"图片"/, "no image/attachment button in the top bar");
  assert.doesNotMatch(top, /show_attach = true/);
  const compStart = mainRs.indexOf("fn composer(&mut self, ui: &mut egui::Ui)");
  const compEnd = mainRs.indexOf("fn confirmation_window", compStart);
  const composer = mainRs.slice(compStart, compEnd);
  assert.match(composer, /"＋ 附件"/);
  assert.match(composer, /attach_clicked = true/);
  assert.match(composer, /show_attach = true/);
  // Composer is nested inside the chat column (same width as messages).
  const chatStart = mainRs.indexOf("fn chat_panel(&mut self, ui: &mut egui::Ui)");
  const chat = mainRs.slice(chatStart, mainRs.indexOf("fn composer(&mut self, ui: &mut egui::Ui)", chatStart));
  assert.match(chat, /self\.composer\(ui\);/);
  assert.match(composer, /\.show\(ui, \|ui\| \{/, "bottom panel uses the nested show() form");
  assert.doesNotMatch(mainRs, /self\.composer\(ui\);[\s\S]{0,200}self\.chat_panel\(ui\)/);
});

test("r35: live discovery is wired: mirror listing + tree validation + hardware-aware filtering", () => {
  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  assert.match(backend, /DISCOVERY_URL = \(\s*"https:\/\/hf-mirror\.com\/api\/models\?filter=gguf&sort=downloads&direction=-1&limit=100"/);
  assert.match(backend, /def _discover_remote_models\(config: dict \| None = None, limit: int = DISCOVERY_MAX_MODELS\)/);
  assert.match(backend, /def _discovery_pick_file\(tree\) -> tuple\[str, int, str\] \| None:/);
  assert.match(backend, /if re\.search\(r"-\\d\{5\}-of-\\d\{5\}", low\):/);
  assert.match(backend, /allowed_mb = \(memory_mb \* 0\.85\) if memory_mb > 0 else 8192\.0/);
  assert.match(backend, /if size \/ \(1024 \* 1024\) > allowed_mb \* 1\.05:/);
  assert.match(backend, /version = f"\{version\}\+live\{len\(discovered\)\}"/);
  assert.match(backend, /_discover_remote_models\(config\)/);
  assert.match(backend, /entry\["catalog_source"\] = "live"/);
  assert.match(backend, /CATALOG_META\.get\("discovered"\)|"discovered": int\(discovered\)/);
  assert.match(backend, /"discovery_error"/);
  assert.match(backend, /EZHOU_AI_DISCOVERY_URL/);
  assert.match(mainRs, /CatalogInfo \{[\s\S]*?discovered: u64/);
  assert.match(mainRs, /fn parse_catalog\(value: &Value\) -> CatalogInfo/);
  assert.match(mainRs, /"最新发现"/);
});

test("r36: models are classified by task, fetched live per family and recommended by local hardware", () => {
  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  for (const label of ["对话", "推理", "办公", "图像生成", "视频"]) {
    assert.ok(backend.includes(label), `backend category label ${label}`);
    assert.ok(mainRs.includes(label), `UI category label ${label}`);
  }
  assert.match(backend, /def _classify_model_category\(/);
  assert.match(backend, /MODEL_TEXT_CATEGORIES = \("chat", "reasoning", "office"\)/);
  assert.match(backend, /"category_label": MODEL_CATEGORIES\.get\(category/);
  assert.match(backend, /"runnable": runnable,/);
  assert.match(backend, /runnable = bool\(engine\.get\("installed"\)\)/);
  assert.match(backend, /sort=lastModified/);
  for (const term of ["search=flux", "search=qwen-image", "search=wan2", "search=hunyuanvideo"]) {
    assert.ok(backend.includes(term), `live listing ${term}`);
  }
  assert.match(backend, /DISCOVERY_MAX_ATTEMPTS_PER_LISTING = 3/);
  assert.match(backend, /DISCOVERY_RETRY_DELAY = 1\.5/);
  assert.match(backend, /time\.sleep\(DISCOVERY_REQUEST_INTERVAL\)/);
  assert.match(backend, /需独立显卡/);
  assert.match(backend, /硬件满足（引擎待装）/);
  assert.match(mainRs, /model_category_filter: String/);
  assert.match(mainRs, /draw_chip\(ui, &model\.category_label/);
  assert.match(mainRs, /fn recommendation_rank\(level: &str\) -> u8/);
  assert.match(mainRs, /按本机硬件适配度排序/);
  assert.match(mainRs, /_ if !model\.runnable =>/);
});

test("r36: status line and chat notices are transient toasts that fade out", () => {
  assert.match(mainRs, /status_changed_at: Instant,/);
  assert.match(mainRs, /last_status_seen: String,/);
  assert.match(mainRs, /fn status_alpha\(&self\) -> Option<f32> \{/);
  assert.match(mainRs, /if elapsed < 3\.6 \{\s*Some\(1\.0\)\s*\} else if elapsed < 4\.6 \{/);
  assert.match(mainRs, /if self\.status != self\.last_status_seen \{\s*self\.last_status_seen = self\.status\.clone\(\);\s*self\.status_changed_at = Instant::now\(\);/);
  const composer = mainRs.slice(mainRs.indexOf("fn composer(&mut self, ui: &mut egui::Ui)"), mainRs.indexOf("fn confirmation_window"));
  assert.doesNotMatch(composer, /status_alpha\(\)/, "r43: status/thinking row no longer sits above the composer");
  assert.doesNotMatch(composer, /RichText::new\(&self\.status\)/);
  assert.match(composer, /\.show_separator_line\(false\)/);
  assert.match(mainRs, /Notice\(String, Option<Instant>\)/);
  assert.match(mainRs, /fn notice\(text: String\) -> UiMessage \{\s*UiMessage::Notice\(text, Some\(Instant::now\(\)\)\)/);
  assert.match(mainRs, /UiMessage::Notice\(_, Some\(at\)\) => now\.duration_since\(\*at\)\.as_secs_f32\(\) < 5\.5/);
  const logic = mainRs.slice(mainRs.indexOf("fn logic(&mut self, ctx: &egui::Context"), mainRs.indexOf("fn ui(&mut self, ui: &mut egui::Ui"));
  assert.match(logic, /self\.messages\.retain\(\|message\| match message \{/);
  assert.match(logic, /ctx\.request_repaint_after\(Duration::from_millis\(120\)\)/);
  assert.match(mainRs, /"render.*status|status_alpha/);
});

test("r37: stable-diffusion.cpp engine, image models and image generation are wired end to end", () => {
  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  assert.match(backend, /SD_CLI = SD_DIR \/ "sd-cli"/);
  assert.match(backend, /def detect_image_engine\(hardware: dict \| None = None\) -> dict:/);
  assert.match(backend, /def generate_image\(/);
  assert.match(backend, /def _cmd_image\(config: dict, args\) -> int:/);
  assert.match(backend, /"-M", "img_gen",/);
  assert.match(backend, /image_parser = sub\.add_parser\("image"/);
  assert.match(backend, /if args\.command == "image":\n        return _cmd_image\(config, args\)/);
  assert.match(backend, /"image_engine": engine,/);
  assert.match(backend, /"image_model": str\(config\.get\("image_model"\) or ""\),/);
  assert.match(backend, /"name": "generate_image",/);
  assert.match(backend, /def _tool_generate_image\(args: dict, ctx: dict\) -> str:/);
  assert.match(backend, /"generate_image": _tool_generate_image,/);
  assert.match(backend, /ctx = \{"auto_approve": auto_approve, "actions": \[\], "config": config\}/);

  const hook = fs.readFileSync(
    path.join(rootDir, "overlay/hooks/normal/0175-ezhou-sd-engine.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /stable-diffusion\.cpp\/releases\/download\/\$\{SD_VERSION\}/);
  assert.match(hook, /sd-\$\{SD_BUILD\}-bin-Linux-Ubuntu-24\.04-x86_64\.zip/);
  assert.match(hook, /sd-\$\{SD_BUILD\}-bin-Linux-Ubuntu-24\.04-x86_64-vulkan\.zip/);
  assert.match(hook, /f260e334c67355a7b40f97121d188c55a683cdb94571ff79c7d8b64293bf99d1/);
  assert.match(hook, /1ad5020b26750e9002e33926f6bcf2f9b94e9c5c3c0e83c04da697ddec0c31e8/);
  assert.match(hook, /\/usr\/local\/lib\/ezhou-ai\/sd-vulkan/);

  const catalog = JSON.parse(fs.readFileSync(path.join(rootDir, "models/catalog.json"), "utf8"));
  assert.equal(catalog.version, "2026.12.28-r40");
  const imageModels = Object.values(catalog.models).filter((m) => m.category === "image");
  assert.ok(imageModels.length >= 2, "curated image models present");
  for (const model of imageModels) {
    assert.match(model.sha256, /^[0-9a-f]{64}$/);
    assert.ok(model.size > 0 && model.repo && model.file && model.min_ram_mb > 0);
  }

  // Desktop: image model buttons, generation window and command wiring.
  assert.match(mainRs, /image_engine: ImageEngineInfo,/);
  assert.match(mainRs, /fn parse_image_engine\(value: &Value\) -> ImageEngineInfo/);
  assert.match(mainRs, /UseImage\(String\)/);
  assert.match(mainRs, /"设为绘图模型"/);
  assert.match(mainRs, /"当前绘图模型"/);
  assert.match(mainRs, /fn use_image_model\(&mut self, name: String\)/);
  assert.match(mainRs, /args\(\["image", "use", name\.as_str\(\)\]\)/);
  assert.match(mainRs, /fn start_image_generation\(&mut self\)/);
  assert.match(mainRs, /"image",\s*"generate",\s*"--json",/);
  assert.match(mainRs, /fn image_generation_window\(&mut self, ctx: &egui::Context\)/);
  assert.match(mainRs, /"生成图片"/);
  assert.match(mainRs, /"正在生成图片，可能需要几十秒到几分钟…"/);
  assert.match(mainRs, /fn load_image_texture\(&mut self, path: &str\)/);
  assert.match(mainRs, /TaskEvent::ImageGenerated\(result\)/);
  assert.match(mainRs, /TaskEvent::ImageUseFinished/);
  assert.match(mainRs, /image_selected: bool,/);
  assert.match(backend, /"image_selected": config\.get\("image_model"\) == name,/);
  assert.match(mainRs, /视频生成尚未支持/);
  assert.match(mainRs, /self\.image_generation_window\(ui\.ctx\(\)\);/);
});

test("r42: password visibility buttons resolve to Fluent eye icons", () => {
  const overlay = path.join(rootDir, "overlay");
  const hook = fs.readFileSync(
    path.join(overlay, "hooks/normal/0046-ezhou-fluent.hook.chroot"),
    "utf8",
  );
  assert.match(hook, /password-show-on\.svg/);
  assert.match(hook, /password-show-off\.svg/);
  assert.match(hook, /org\.remmina\.Remmina-password-reveal-symbolic\.svg/);
  assert.match(hook, /org\.remmina\.Remmina-password-conceal-symbolic\.svg/);
  assert.match(hook, /for size in 16x16 22x22 24x24/);
  for (const name of [
    "org.remmina.Remmina-password-reveal-symbolic.svg",
    "org.remmina.Remmina-password-conceal-symbolic.svg",
  ]) {
    assert.ok(
      fs.existsSync(
        path.join(
          overlay,
          "includes.chroot/usr/share/icons/Fluent/24x24/actions",
          name,
        ),
      ),
      `missing Fluent eye source ${name}`,
    );
  }
});

test("r45: local chat requests enable repetition penalties and DRY", () => {
  const backend = fs.readFileSync(
    path.join(
      rootDir,
      "overlay/includes.chroot/usr/local/bin/ezhou-ai",
    ),
    "utf8",
  );
  for (const field of [
    "repeat_penalty",
    "repeat_last_n",
    "presence_penalty",
    "frequency_penalty",
    "dry_multiplier",
    "dry_allowed_length",
    "dry_penalty_last_n",
  ]) {
    assert.match(
      backend,
      new RegExp(`"${field}":`),
      `r45: the chat sampler must send ${field}`,
    );
  }
  assert.match(backend, /def _sampling_payload\(\) -> dict:/);
  assert.match(backend, /"repeat_penalty": 1\.12/);
  assert.match(backend, /"dry_multiplier": 0\.8/);
  assert.match(
    backend,
    /"temperature": 0\.6,[\s\S]{0,240}"repeat_penalty": 1\.12/,
    "r45: sampling defaults must not stay at the old near-greedy 0.2 temperature",
  );
  const calls = backend.match(/payload\.update\(_sampling_payload\(\)\)/g) || [];
  assert.equal(
    calls.length,
    2,
    "both the buffered and streamed chat paths must apply the sampler",
  );
});

test("r47: local AI compacts old turns and keeps rolling long-term summaries", () => {
  const backend = fs.readFileSync(
    path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai"),
    "utf8",
  );
  for (const name of [
    "_estimate_tokens",
    "_messages_tokens",
    "_prompt_budget",
    "_safe_max_tokens",
    "_summarize_dropped",
    "_remember_conversation_summary",
    "_apply_state_summary",
    "_compact_context",
  ]) {
    assert.match(backend, new RegExp(`def ${name}\\(`), `r47: missing ${name}`);
  }
  assert.match(backend, /conversation_summary/);
  assert.match(backend, /此前对话摘要/);
  assert.match(backend, /_compact_context\(url, config, messages, state\)/);
  assert.match(
    backend,
    /_bridge_turn\(user_text, messages, config, url, state\)/,
  );
  assert.match(backend, /def _bridge_turn\([\s\S]*?state: dict \| None = None/);
  assert.equal(
    (backend.match(/"max_tokens": _safe_max_tokens\(config, messages\)/g) || [])
      .length,
    2,
    "r47: both buffered and streamed chat requests must respect the remaining context",
  );
  assert.match(backend, /messages\[:\] = \[messages\[0\]\]/);
  assert.match(backend, /state\["summary"\] = summary/);
});
