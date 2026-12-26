use eframe::egui::{self, Color32, RichText};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver, Sender, TryRecvError};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const APP_TITLE: &str = "鄂州品牌网 AI 助手";
const AI_BIN: &str = "/usr/local/bin/ezhou-ai";
const CJK_FONT: &str = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc";
const COMPOSER_INPUT_ID: &str = "ezhou-ai-composer-input";
/// The composer accepts long, multi-paragraph chores. `TextEdit` defaults to
/// unlimited input; spell out a generous cap so a future refactor cannot
/// accidentally reintroduce a short truncation limit.
const MAX_INPUT_CHARS: usize = 16_000;

fn ai_bin() -> String {
    std::env::var("EZHOU_AI_BIN").unwrap_or_else(|_| AI_BIN.to_owned())
}

fn cjk_font_path() -> String {
    std::env::var("EZHOU_AI_CJK_FONT").unwrap_or_else(|_| CJK_FONT.to_owned())
}

/// Total physical RAM in MiB, read from /proc/meminfo on Linux. Returns None
/// on other platforms (or if the file is unavailable) so the hint is skipped.
fn total_memory_mb() -> Option<u64> {
    #[cfg(target_os = "linux")]
    {
        let text = fs::read_to_string("/proc/meminfo").ok()?;
        let line = text.lines().find(|line| line.starts_with("MemTotal:"))?;
        let kb: u64 = line.split_whitespace().nth(1)?.parse().ok()?;
        return Some(kb / 1024);
    }
    #[allow(unreachable_code)]
    None
}

// ---------------------------------------------------------------------------
// Themes: four selectable colour schemes, persisted in
// $XDG_CONFIG_HOME/ezhou-ai/ui.json ("theme": midnight|dawn|ocean|forest).
// ---------------------------------------------------------------------------

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum AppTheme {
    Midnight,
    Dawn,
    Ocean,
    Forest,
}

#[derive(Clone, Copy)]
struct Palette {
    bg: Color32,
    panel: Color32,
    card: Color32,
    card_hover: Color32,
    text: Color32,
    muted: Color32,
    accent: Color32,
    accent_soft: Color32,
    on_accent: Color32,
    border: Color32,
    input_bg: Color32,
    selection: Color32,
    success: Color32,
    warning: Color32,
    danger: Color32,
}

impl AppTheme {
    const ALL: [AppTheme; 4] = [
        AppTheme::Midnight,
        AppTheme::Dawn,
        AppTheme::Ocean,
        AppTheme::Forest,
    ];

    fn key(self) -> &'static str {
        match self {
            AppTheme::Midnight => "midnight",
            AppTheme::Dawn => "dawn",
            AppTheme::Ocean => "ocean",
            AppTheme::Forest => "forest",
        }
    }

    fn from_key(key: &str) -> AppTheme {
        match key.trim().to_lowercase().as_str() {
            "dawn" | "light" | "warm" => AppTheme::Dawn,
            "ocean" | "blue" => AppTheme::Ocean,
            "forest" | "green" => AppTheme::Forest,
            _ => AppTheme::Midnight,
        }
    }

    fn name(self) -> &'static str {
        match self {
            AppTheme::Midnight => "深空黑",
            AppTheme::Dawn => "暖阳白",
            AppTheme::Ocean => "海盐蓝",
            AppTheme::Forest => "松林绿",
        }
    }

    fn short(self) -> &'static str {
        match self {
            AppTheme::Midnight => "深夜专注",
            AppTheme::Dawn => "明亮纸张",
            AppTheme::Ocean => "海风办公",
            AppTheme::Forest => "护眼自然",
        }
    }

    fn is_dark(self) -> bool {
        !matches!(self, AppTheme::Dawn)
    }

    fn palette(self) -> Palette {
        let c = |r: u8, g: u8, b: u8| Color32::from_rgb(r, g, b);
        match self {
            AppTheme::Midnight => Palette {
                bg: c(21, 22, 26),
                panel: c(28, 30, 35),
                card: c(36, 39, 46),
                card_hover: c(46, 50, 60),
                text: c(236, 238, 242),
                muted: c(154, 161, 174),
                accent: c(224, 84, 62),
                accent_soft: c(74, 35, 32),
                on_accent: c(255, 255, 255),
                border: c(51, 54, 62),
                input_bg: c(17, 19, 23),
                selection: c(64, 52, 51),
                success: c(76, 195, 138),
                warning: c(224, 168, 79),
                danger: c(240, 106, 106),
            },
            AppTheme::Dawn => Palette {
                bg: c(245, 241, 234),
                panel: c(255, 252, 247),
                card: c(255, 255, 255),
                card_hover: c(242, 236, 226),
                text: c(38, 34, 29),
                muted: c(112, 104, 94),
                accent: c(192, 57, 43),
                accent_soft: c(251, 234, 229),
                on_accent: c(255, 255, 255),
                border: c(226, 218, 205),
                input_bg: c(255, 255, 255),
                selection: c(246, 213, 204),
                success: c(30, 142, 90),
                warning: c(168, 107, 18),
                danger: c(185, 58, 58),
            },
            AppTheme::Ocean => Palette {
                bg: c(14, 27, 42),
                panel: c(18, 36, 56),
                card: c(23, 48, 74),
                card_hover: c(30, 60, 90),
                text: c(232, 241, 250),
                muted: c(146, 168, 191),
                accent: c(61, 165, 224),
                accent_soft: c(22, 58, 85),
                on_accent: c(6, 24, 36),
                border: c(35, 64, 91),
                input_bg: c(11, 23, 36),
                selection: c(28, 65, 94),
                success: c(91, 209, 162),
                warning: c(231, 181, 92),
                danger: c(255, 123, 123),
            },
            AppTheme::Forest => Palette {
                bg: c(17, 32, 26),
                panel: c(21, 40, 31),
                card: c(27, 50, 39),
                card_hover: c(36, 66, 53),
                text: c(234, 244, 238),
                muted: c(154, 181, 166),
                accent: c(76, 195, 138),
                accent_soft: c(29, 60, 45),
                on_accent: c(6, 33, 15),
                border: c(42, 71, 56),
                input_bg: c(13, 26, 20),
                selection: c(33, 68, 54),
                success: c(116, 219, 169),
                warning: c(224, 178, 91),
                danger: c(255, 128, 128),
            },
        }
    }
}

/// WCAG relative luminance / contrast ratio; used by the theme self-test.
fn contrast_ratio(a: Color32, b: Color32) -> f32 {
    fn channel(value: u8) -> f32 {
        let v = value as f32 / 255.0;
        if v <= 0.03928 {
            v / 12.92
        } else {
            ((v + 0.055) / 1.055).powf(2.4)
        }
    }
    let lum = |color: Color32| {
        0.2126 * channel(color.r()) + 0.7152 * channel(color.g()) + 0.0722 * channel(color.b())
    };
    let (la, lb) = (lum(a), lum(b));
    let (hi, lo) = if la > lb { (la, lb) } else { (lb, la) };
    (hi + 0.05) / (lo + 0.05)
}

fn apply_theme(ctx: &egui::Context, theme: AppTheme) {
    use egui::{CornerRadius, Margin, Stroke, Theme, Visuals};
    let p = theme.palette();
    let mut v = if theme.is_dark() {
        Visuals::dark()
    } else {
        Visuals::light()
    };
    v.dark_mode = theme.is_dark();
    v.panel_fill = p.bg;
    v.window_fill = p.panel;
    v.extreme_bg_color = p.input_bg;
    v.faint_bg_color = p.card;
    v.hyperlink_color = p.accent;
    v.warn_fg_color = p.warning;
    v.error_fg_color = p.danger;
    v.window_stroke = Stroke::new(1.0, p.border);
    v.window_corner_radius = CornerRadius::same(14);
    v.menu_corner_radius = CornerRadius::same(10);
    v.selection.bg_fill = p.selection;
    v.selection.stroke = Stroke::new(1.0, p.text);
    let w = &mut v.widgets;
    w.noninteractive.bg_fill = p.panel;
    w.noninteractive.weak_bg_fill = p.card;
    w.noninteractive.bg_stroke = Stroke::new(1.0, p.border);
    w.noninteractive.fg_stroke = Stroke::new(1.0, p.text);
    w.noninteractive.corner_radius = CornerRadius::same(10);
    for (widget, fill, text, stroke) in [
        (&mut w.inactive, p.card, p.text, p.border),
        (&mut w.hovered, p.card_hover, p.text, p.accent),
        (&mut w.active, p.accent, p.on_accent, p.accent),
        (&mut w.open, p.accent_soft, p.text, p.accent),
    ] {
        widget.weak_bg_fill = fill;
        widget.bg_fill = fill;
        widget.bg_stroke = Stroke::new(1.0, stroke);
        widget.fg_stroke = Stroke::new(1.0, text);
        widget.corner_radius = CornerRadius::same(8);
    }
    let egui_theme = if theme.is_dark() {
        Theme::Dark
    } else {
        Theme::Light
    };
    ctx.set_theme(egui_theme);
    ctx.set_visuals_of(egui_theme, v);
    ctx.style_mut_of(egui_theme, |style| {
        style.spacing.item_spacing = egui::vec2(8.0, 8.0);
        style.spacing.button_padding = egui::vec2(12.0, 6.0);
        style.spacing.window_margin = Margin::same(14);
        style.spacing.menu_margin = Margin::same(8);
        style.spacing.indent = 16.0;
    });
}

fn config_home() -> PathBuf {
    if let Some(value) = std::env::var_os("XDG_CONFIG_HOME") {
        if !value.is_empty() {
            return PathBuf::from(value);
        }
    }
    PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".config")
}

fn ui_config_path() -> PathBuf {
    config_home().join("ezhou-ai").join("ui.json")
}

fn load_saved_theme() -> AppTheme {
    if let Ok(value) = std::env::var("EZHOU_AI_THEME") {
        if !value.trim().is_empty() {
            return AppTheme::from_key(&value);
        }
    }
    fs::read_to_string(ui_config_path())
        .ok()
        .and_then(|text| serde_json::from_str::<Value>(&text).ok())
        .and_then(|value| value.get("theme").and_then(Value::as_str).map(str::to_owned))
        .map(|key| AppTheme::from_key(&key))
        .unwrap_or(AppTheme::Midnight)
}

fn save_theme(theme: AppTheme) {
    let path = ui_config_path();
    let mut value = fs::read_to_string(&path)
        .ok()
        .and_then(|text| serde_json::from_str::<Value>(&text).ok())
        .unwrap_or_else(|| json!({}));
    if !value.is_object() {
        value = json!({});
    }
    value["theme"] = json!(theme.key());
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let _ = fs::write(&path, serde_json::to_string_pretty(&value).unwrap_or_default());
}

fn theme_self_test() -> Result<(), String> {
    let mut keys = std::collections::HashSet::new();
    for theme in AppTheme::ALL {
        if !keys.insert(theme.key()) {
            return Err(format!("duplicate theme key {}", theme.key()));
        }
        if AppTheme::from_key(theme.key()) != theme {
            return Err(format!("theme key {} does not round-trip", theme.key()));
        }
        let p = theme.palette();
        let text = contrast_ratio(p.text, p.bg);
        let card_text = contrast_ratio(p.text, p.card);
        let muted = contrast_ratio(p.muted, p.bg);
        let accent = contrast_ratio(p.accent, p.bg);
        let on_accent = contrast_ratio(p.on_accent, p.accent);
        if text < 7.0 || card_text < 7.0 {
            return Err(format!(
                "theme {} text contrast too low: text/bg={:.2} text/card={:.2}",
                theme.key(),
                text,
                card_text
            ));
        }
        if muted < 3.0 || accent < 2.0 || on_accent < 3.0 {
            return Err(format!(
                "theme {} contrast too low: muted={:.2} accent={:.2} on_accent={:.2}",
                theme.key(),
                muted,
                accent,
                on_accent
            ));
        }
    }
    // Applying every palette to a real egui context must not panic and the
    // root panel colour must change accordingly.
    let ctx = egui::Context::default();
    for theme in AppTheme::ALL {
        apply_theme(&ctx, theme);
        let applied = ctx.global_style().visuals.panel_fill;
        if applied != theme.palette().bg {
            return Err(format!("theme {} was not applied to the egui context", theme.key()));
        }
    }
    Ok(())
}

/// winit's X11 backend opens the system input method through XIM and reads
/// `XMODIFIERS` when the event loop starts. The desktop session exports it
/// through `/etc/environment`, but a direct terminal/autostart invocation can
/// miss that. Fill in the distro's fcitx5 setting only when it is absent so
/// Ctrl+Space / Win+Space keep working no matter how the app was started.
fn ensure_linux_input_method_env() {
    #[cfg(target_os = "linux")]
    if std::env::var_os("XMODIFIERS").is_none() {
        std::env::set_var("XMODIFIERS", "@im=fcitx");
    }
}

/// Single definition of the composer text field so the real UI and the
/// headless regression self-test exercise exactly the same configuration.
fn composer_text_edit(input: &mut String, desired_width: f32) -> egui::TextEdit<'_> {
    egui::TextEdit::multiline(input)
        .id(egui::Id::unique(COMPOSER_INPUT_ID))
        .hint_text("输入办公任务，Ctrl+Enter 发送…")
        .desired_rows(2)
        .desired_width(desired_width)
        .char_limit(MAX_INPUT_CHARS)
}

/// Drive the composer for a number of frames. The first frame only takes
/// keyboard focus; subsequent frames supply the events under test.
fn drive_composer(input: &mut String, frames: &[Vec<egui::Event>]) {
    let ctx = egui::Context::default();
    let mut focus_requested = false;
    for (index, events) in frames.iter().enumerate() {
        let mut raw = egui::RawInput::default();
        raw.screen_rect = Some(egui::Rect::from_min_size(
            egui::pos2(0.0, 0.0),
            egui::vec2(1024.0, 600.0),
        ));
        raw.time = Some(index as f64 * 0.1);
        raw.events = events.clone();
        let output = ctx.run_ui(raw, |ui| {
            egui::CentralPanel::default().show(ui, |ui| {
                let response = ui.add(composer_text_edit(input, 640.0));
                if !focus_requested {
                    response.request_focus();
                    focus_requested = true;
                }
            });
        });
        // We have no renderer in this headless test; discard the paint
        // deltas explicitly instead of tripping epaint's drop assertion.
        output.drop_without_applying_deltas();
    }
}

/// Regression checks for the r31 input bug reports. They run headlessly (no
/// display or IME daemon needed) and are also part of `--self-test`, which CI
/// executes before the windowed smoke test.
fn run_composer_self_test() -> Result<(), String> {
    // 1. Ordinary typing: several chunks must append to a complete long text.
    //    r31 stopped accepting input after the first two characters.
    let chunks = [
        "请帮我整理",
        "本周的销售数据，",
        "并生成一份包含图表和分析结论的 Word 报告。",
        "另外把结果保存到桌面。",
    ];
    let mut input = String::new();
    let mut frames = vec![Vec::new()];
    for chunk in chunks {
        frames.push(vec![egui::Event::Text(chunk.to_owned())]);
    }
    drive_composer(&mut input, &frames);
    let expected = chunks.concat();
    if input != expected {
        return Err(format!(
            "typed text mismatch: expected {expected:?}, got {input:?}"
        ));
    }
    if input.chars().count() <= 2 {
        return Err("composer still truncates typing after two characters".to_owned());
    }

    // 2. IME composition: preedit -> commit -> next preedit -> commit -> text.
    //    Nothing may be dropped, duplicated, or limited to the first phrase.
    let preedit = |text: &str| {
        egui::Event::Ime(egui::ImeEvent::Preedit {
            text: text.to_owned(),
            active_range_chars: None,
        })
    };
    let commit = |text: &str| egui::Event::Ime(egui::ImeEvent::Commit(text.to_owned()));
    let mut input = String::new();
    let frames = vec![
        Vec::new(),
        vec![preedit("ni hao")],
        vec![commit("你好")],
        vec![preedit("shi jie")],
        vec![commit("世界")],
        vec![egui::Event::Text("！".to_owned())],
    ];
    drive_composer(&mut input, &frames);
    if input != "你好世界！" {
        return Err(format!(
            "IME composition sequence mismatch: expected \"你好世界！\", got {input:?}"
        ));
    }

    // 3. The editor must accept a long single input event (paste) and retain
    //    the complete text instead of silently cutting it at two characters.
    let long = "这是一段用于验证输入框能够接受完整长文本的测试内容。".repeat(20);
    let mut input = String::new();
    let frames = vec![Vec::new(), vec![egui::Event::Text(long.clone())]];
    drive_composer(&mut input, &frames);
    if input != long {
        return Err(format!(
            "long text paste mismatch: expected {} chars, got {}",
            long.chars().count(),
            input.chars().count()
        ));
    }
    Ok(())
}

fn main() -> eframe::Result<()> {
    if std::env::args().any(|arg| arg == "--version") {
        println!("ezhou-ai-desktop {}", env!("CARGO_PKG_VERSION"));
        return Ok(());
    }
    if std::env::args().any(|arg| arg == "--self-test") {
        let (rgba, width, height) = load_logo_rgba();
        let font_path = cjk_font_path();
        let font_ok = std::path::Path::new(&font_path).is_file();
        println!(
            "logo={}x{} pixels={} cjk_font={}",
            width,
            height,
            rgba.len(),
            if font_ok { "ok" } else { "missing" }
        );
        if !font_ok {
            std::process::exit(1);
        }
        if let Err(err) = run_composer_self_test() {
            eprintln!("composer self-test failed: {err}");
            std::process::exit(1);
        }
        if let Err(err) = theme_self_test() {
            eprintln!("theme self-test failed: {err}");
            std::process::exit(1);
        }
        println!("composer_input=ok ime_sequence=ok");
        println!("themes=4 contrast=ok");
        return Ok(());
    }
    ensure_linux_input_method_env();
    let (rgba, width, height) = load_logo_rgba();
    let icon = Arc::new(egui::IconData {
        rgba,
        width,
        height,
    });
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_title(APP_TITLE)
            .with_app_id("ezhou-ai")
            .with_inner_size([1080.0, 740.0])
            .with_min_inner_size([760.0, 520.0])
            .with_icon(icon),
        ..Default::default()
    };
    eframe::run_native(
        APP_TITLE,
        options,
        Box::new(|cc| Ok(Box::new(EzhouAiApp::new(cc)))),
    )
}

fn load_logo_rgba() -> (Vec<u8>, u32, u32) {
    let image = image::load_from_memory(include_bytes!(
        "../../../branding/generated/ezhou-logo.png"
    ))
    .expect("embedded Ezhou logo is valid PNG")
    .to_rgba8();
    let (width, height) = image.dimensions();
    (image.into_raw(), width, height)
}

fn setup_fonts(ctx: &egui::Context) {
    let mut fonts = egui::FontDefinitions::default();
    let font_path = cjk_font_path();
    match fs::read(&font_path) {
        Ok(bytes) => {
            let mut data = egui::FontData::from_owned(bytes);
            // Index 2 is the Simplified Chinese face in Noto Sans CJK TTC.
            data.index = 2;
            fonts
                .font_data
                .insert("ezhou-cjk".to_owned(), Arc::new(data));
            for family in [egui::FontFamily::Proportional, egui::FontFamily::Monospace] {
                fonts
                    .families
                    .entry(family)
                    .or_default()
                    .push("ezhou-cjk".to_owned());
            }
            ctx.set_fonts(fonts);
        }
        Err(err) => {
            eprintln!("无法加载中文字体 {font_path}: {err}");
        }
    }
}

#[derive(Clone)]
struct ModelInfo {
    name: String,
    label: String,
    params: String,
    version: String,
    description: String,
    size: u64,
    installed: bool,
    selected: bool,
    min_ram_mb: u64,
    recommended_ram_mb: u64,
    min_vram_mb: u64,
    rec_level: String,
    rec_label: String,
    rec_reason: String,
    download: DownloadInfo,
}

#[derive(Clone, Default)]
struct DownloadInfo {
    status: String,
    downloaded: u64,
    total: u64,
    percent: f64,
    speed_bps: f64,
    eta_seconds: Option<f64>,
    error: String,
}

#[derive(Clone, Default)]
struct HardwareInfo {
    backend: String,
    accelerated: bool,
    summary: String,
    reason: String,
    device: String,
    threads: u64,
    memory_mb: u64,
    vram_mb: u64,
}

#[derive(Clone)]
struct MemoryItem {
    id: String,
    text: String,
    kind: String,
}

#[derive(Clone, PartialEq, Eq)]
enum AttachmentStatus {
    Parsing,
    Ready,
    Failed(String),
}

#[derive(Clone)]
struct AttachmentInfo {
    name: String,
    kind: String,
    chars: usize,
    width: Option<u64>,
    height: Option<u64>,
    note: String,
    text: String,
}

#[derive(Clone)]
struct AttachmentState {
    path: String,
    name: String,
    status: AttachmentStatus,
    info: Option<AttachmentInfo>,
}

#[derive(Clone)]
struct ConfirmRequest {
    id: String,
    name: String,
    arguments: String,
}

enum UiMessage {
    User(String),
    Assistant(String),
    AssistantPartial(String),
    Tool {
        id: String,
        name: String,
        arguments: String,
        result: Option<String>,
    },
    Notice(String),
    Error(String),
}

enum ModelAction {
    Refresh,
    Download(String),
    Use(String),
    Pause(String),
    Cancel(String),
}

enum TaskEvent {
    ModelsLoaded(Result<(String, Vec<ModelInfo>, Option<HardwareInfo>), String>),
    DownloadFinished {
        name: String,
        ok: bool,
        message: String,
    },
    UseFinished {
        name: String,
        ok: bool,
        message: String,
    },
    DownloadProgress(HashMap<String, DownloadInfo>),
    DownloadControlDone,
    AttachmentLoaded {
        path: String,
        result: Result<AttachmentInfo, String>,
    },
}

fn spawn_bridge(
    ctx: egui::Context,
) -> Result<(Arc<Mutex<ChildStdin>>, Receiver<Value>, Child), String> {
    let mut child = Command::new(ai_bin())
        .arg("gui-bridge")
        .env("PYTHONUTF8", "1")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|err| format!("无法启动助手后端：{err}"))?;
    let stdin = child
        .stdin
        .take()
        .ok_or_else(|| "无法连接助手后端输入".to_owned())?;
    let stdout = child
        .stdout
        .take()
        .ok_or_else(|| "无法连接助手后端输出".to_owned())?;
    let (tx, rx) = mpsc::channel::<Value>();
    thread::spawn(move || {
        let reader = BufReader::new(stdout);
        for line in reader.lines() {
            let Ok(line) = line else { break };
            if let Ok(value) = serde_json::from_str::<Value>(&line) {
                if tx.send(value).is_err() {
                    break;
                }
                ctx.request_repaint();
            }
        }
        ctx.request_repaint();
    });
    Ok((Arc::new(Mutex::new(stdin)), rx, child))
}

struct EzhouAiApp {
    ctx: egui::Context,
    logo: egui::TextureHandle,
    bridge_in: Option<Arc<Mutex<ChildStdin>>>,
    bridge_child: Option<Child>,
    bridge_rx: Option<Receiver<Value>>,
    bridge_ready: bool,
    bridge_error: Option<String>,
    messages: Vec<UiMessage>,
    input: String,
    focus_composer: bool,
    input_dump_path: Option<PathBuf>,
    last_dumped_input: String,
    busy: bool,
    status: String,
    pending_confirm: Option<ConfirmRequest>,
    models: Vec<ModelInfo>,
    selected_model: String,
    models_loaded: bool,
    models_error: Option<String>,
    show_models: bool,
    downloading: HashSet<String>,
    progress_inflight: bool,
    last_progress_poll: Option<Instant>,
    hardware: Option<HardwareInfo>,
    theme: AppTheme,
    show_memory: bool,
    memory_items: Vec<MemoryItem>,
    memory_analysis: String,
    memory_loaded: bool,
    learn_enabled: bool,
    usage_insights: bool,
    show_attach: bool,
    attach_path: String,
    attachments: Vec<AttachmentState>,
    task_tx: Sender<TaskEvent>,
    task_rx: Receiver<TaskEvent>,
}

impl EzhouAiApp {
    fn new(cc: &eframe::CreationContext<'_>) -> Self {
        setup_fonts(&cc.egui_ctx);
        let theme = load_saved_theme();
        apply_theme(&cc.egui_ctx, theme);
        let (rgba, width, height) = load_logo_rgba();
        let color_image =
            egui::ColorImage::from_rgba_unmultiplied([width as usize, height as usize], &rgba);
        let logo = cc.egui_ctx.load_texture(
            "ezhou-logo",
            color_image,
            egui::TextureOptions::LINEAR,
        );
        let (task_tx, task_rx) = mpsc::channel();
        let input_dump_path = std::env::var_os("EZHOU_AI_INPUT_FILE").map(PathBuf::from);
        if let Some(path) = &input_dump_path {
            // Test hook for the X11/IME harness: expose the real composer
            // buffer without depending on OCR or a debugger.
            let _ = fs::write(path, "");
        }
        let mut app = Self {
            ctx: cc.egui_ctx.clone(),
            logo,
            bridge_in: None,
            bridge_child: None,
            bridge_rx: None,
            bridge_ready: false,
            bridge_error: None,
            messages: Vec::new(),
            input: String::new(),
            // Opening the assistant should put the caret straight into the
            // composer (and set up the IME context before the user types).
            focus_composer: true,
            input_dump_path,
            last_dumped_input: String::new(),
            busy: false,
            status: "正在连接本地助手…".to_owned(),
            pending_confirm: None,
            models: Vec::new(),
            selected_model: String::new(),
            models_loaded: false,
            models_error: None,
            show_models: false,
            downloading: HashSet::new(),
            progress_inflight: false,
            last_progress_poll: None,
            hardware: None,
            theme,
            show_memory: false,
            memory_items: Vec::new(),
            memory_analysis: String::new(),
            memory_loaded: false,
            learn_enabled: true,
            usage_insights: false,
            show_attach: false,
            attach_path: String::new(),
            attachments: Vec::new(),
            task_tx,
            task_rx,
        };
        app.start_bridge();
        app.refresh_models();
        app
    }

    fn start_bridge(&mut self) {
        if let Some(mut child) = self.bridge_child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
        self.bridge_in = None;
        self.bridge_rx = None;
        self.bridge_ready = false;
        self.pending_confirm = None;
        self.busy = false;
        self.messages.clear();
        match spawn_bridge(self.ctx.clone()) {
            Ok((stdin, rx, child)) => {
                self.bridge_in = Some(stdin);
                self.bridge_rx = Some(rx);
                self.bridge_child = Some(child);
                self.bridge_error = None;
                self.status = "正在连接本地助手…".to_owned();
            }
            Err(err) => {
                self.bridge_error = Some(err);
                self.status = "助手后端未连接".to_owned();
            }
        }
    }

    fn send_bridge(&mut self, value: Value) -> bool {
        let Some(stdin) = &self.bridge_in else {
            return false;
        };
        let Ok(mut writer) = stdin.lock() else {
            return false;
        };
        let ok = writeln!(writer, "{}", value).is_ok() && writer.flush().is_ok();
        if !ok {
            self.bridge_error = Some("无法向助手后端发送消息".to_owned());
        }
        ok
    }

    fn send_confirm(&mut self, id: &str, approved: bool) {
        let payload = json!({
            "type": "confirm",
            "id": id,
            "approved": approved,
        });
        self.send_bridge(payload);
        self.pending_confirm = None;
        self.status = if approved {
            "已允许，继续执行…".to_owned()
        } else {
            "已拒绝该操作".to_owned()
        };
    }

    fn refresh_models(&mut self) {
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        self.models_error = None;
        thread::spawn(move || {
            let result = Command::new(ai_bin())
                .args(["models", "--json"])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let event = match result {
                Ok(output) if output.status.success() => match serde_json::from_slice::<Value>(
                    &output.stdout,
                ) {
                    Ok(value) => {
                        let selected = value
                            .get("selected")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_owned();
                        let hardware = value
                            .get("hardware")
                            .map(parse_hardware)
                            .filter(|hw| !hw.summary.is_empty() || hw.backend != "cpu");
                        let models = value
                            .get("models")
                            .and_then(Value::as_array)
                            .map(|items| items.iter().filter_map(parse_model).collect())
                            .unwrap_or_default();
                        TaskEvent::ModelsLoaded(Ok((selected, models, hardware)))
                    }
                    Err(err) => TaskEvent::ModelsLoaded(Err(format!(
                        "无法解析模型列表：{err}"
                    ))),
                },
                Ok(output) => TaskEvent::ModelsLoaded(Err(format!(
                    "读取模型列表失败：{}",
                    tail_text(&String::from_utf8_lossy(&output.stderr), 600)
                ))),
                Err(err) => {
                    TaskEvent::ModelsLoaded(Err(format!("无法运行模型列表命令：{err}")))
                }
            };
            let _ = tx.send(event);
            ctx.request_repaint();
        });
    }

    fn start_download(&mut self, name: String) {
        if self.downloading.contains(&name) {
            return;
        }
        self.downloading.insert(name.clone());
        self.messages.push(UiMessage::Notice(format!(
            "开始下载模型 {name}，下载完成后即可离线使用。"
        )));
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let output = Command::new(ai_bin())
                .args(["download", name.as_str()])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let event = match output {
                Ok(output) if output.status.success() => TaskEvent::DownloadFinished {
                    name,
                    ok: true,
                    message: "模型下载完成，已设为当前模型。".to_owned(),
                },
                Ok(output) => TaskEvent::DownloadFinished {
                    name,
                    ok: false,
                    message: tail_text(&String::from_utf8_lossy(&output.stderr), 1000),
                },
                Err(err) => TaskEvent::DownloadFinished {
                    name,
                    ok: false,
                    message: format!("无法运行下载命令：{err}"),
                },
            };
            let _ = tx.send(event);
            ctx.request_repaint();
        });
    }

    fn pause_download(&mut self, name: String) {
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let _ = Command::new(ai_bin())
                .args(["download-pause", name.as_str()])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let _ = tx.send(TaskEvent::DownloadControlDone);
            ctx.request_repaint();
        });
    }

    fn cancel_download(&mut self, name: String) {
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let _ = Command::new(ai_bin())
                .args(["download-cancel", name.as_str()])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let _ = tx.send(TaskEvent::DownloadControlDone);
            ctx.request_repaint();
        });
    }

    /// Poll persisted download state while the manager is open or a transfer
    /// is active. Cheap: one `ezhou-ai download-status --json` every ~600 ms.
    fn poll_download_progress(&mut self) {
        let active = self
            .models
            .iter()
            .any(|m| m.download.status == "downloading" || m.download.status == "verifying");
        if !(self.show_models || active) || self.progress_inflight {
            return;
        }
        if let Some(last) = self.last_progress_poll {
            if last.elapsed() < Duration::from_millis(600) {
                return;
            }
        }
        self.progress_inflight = true;
        self.last_progress_poll = Some(Instant::now());
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let mut map = HashMap::new();
            if let Ok(output) = Command::new(ai_bin())
                .args(["download-status", "--json"])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output()
            {
                if output.status.success() {
                    if let Ok(value) = serde_json::from_slice::<Value>(&output.stdout) {
                        if let Some(downloads) = value.get("downloads").and_then(Value::as_object) {
                            for (name, state) in downloads {
                                map.insert(name.clone(), parse_download(state));
                            }
                        }
                    }
                }
            }
            let _ = tx.send(TaskEvent::DownloadProgress(map));
            ctx.request_repaint();
        });
    }

    fn add_attachment_path(&mut self, raw_path: String) {
        let raw_path = raw_path.trim().trim_matches('"').to_owned();
        if raw_path.is_empty() || self.attachments.iter().any(|a| a.path == raw_path) {
            return;
        }
        let name = PathBuf::from(&raw_path)
            .file_name()
            .map(|part| part.to_string_lossy().to_string())
            .unwrap_or_else(|| raw_path.clone());
        if self.attachments.len() >= 4 {
            self.messages
                .push(UiMessage::Notice("一次最多附加 4 个文件。".to_owned()));
            return;
        }
        self.attachments.push(AttachmentState {
            path: raw_path.clone(),
            name,
            status: AttachmentStatus::Parsing,
            info: None,
        });
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let output = Command::new(ai_bin())
                .args(["extract", raw_path.as_str(), "--json"])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let result = match output {
                Ok(output) if output.status.success() => {
                    match serde_json::from_slice::<Value>(&output.stdout) {
                        Ok(value) => parse_attachment(&raw_path, &value),
                        Err(err) => Err(format!("无法解析附件结果：{err}")),
                    }
                }
                Ok(output) => Err(tail_text(
                    &String::from_utf8_lossy(&output.stderr),
                    300,
                )),
                Err(err) => Err(format!("无法运行附件解析命令：{err}")),
            };
            let _ = tx.send(TaskEvent::AttachmentLoaded {
                path: raw_path,
                result,
            });
            ctx.request_repaint();
        });
    }

    fn remove_attachment(&mut self, path: &str) {
        self.attachments.retain(|a| a.path != path);
    }

    fn use_model(&mut self, name: String) {
        self.messages
            .push(UiMessage::Notice(format!("正在切换到模型 {name}…")));
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let output = Command::new(ai_bin())
                .args(["use", name.as_str()])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let event = match output {
                Ok(output) if output.status.success() => {
                    TaskEvent::UseFinished {
                        name,
                        ok: true,
                        message: "已切换模型。下一次发送消息时生效。".to_owned(),
                    }
                }
                Ok(output) => TaskEvent::UseFinished {
                    name,
                    ok: false,
                    message: tail_text(&String::from_utf8_lossy(&output.stderr), 1000),
                },
                Err(err) => TaskEvent::UseFinished {
                    name,
                    ok: false,
                    message: format!("无法运行切换模型命令：{err}"),
                },
            };
            let _ = tx.send(event);
            ctx.request_repaint();
        });
    }

    fn poll_bridge(&mut self) {
        let mut events = Vec::new();
        let mut disconnected = false;
        if let Some(rx) = &self.bridge_rx {
            loop {
                match rx.try_recv() {
                    Ok(value) => events.push(value),
                    Err(TryRecvError::Empty) => break,
                    Err(TryRecvError::Disconnected) => {
                        disconnected = true;
                        break;
                    }
                }
            }
        }
        for value in events {
            self.handle_bridge_event(value);
        }
        if disconnected {
            self.bridge_rx = None;
            self.bridge_in = None;
            self.bridge_ready = false;
            self.busy = false;
            self.pending_confirm = None;
            if let Some(mut child) = self.bridge_child.take() {
                let _ = child.kill();
                let _ = child.wait();
            }
            self.bridge_error = Some("助手后端已断开，请点击“重新连接”。".to_owned());
            self.status = "助手后端已断开".to_owned();
        }
    }

    fn poll_tasks(&mut self) {
        while let Ok(event) = self.task_rx.try_recv() {
            match event {
                TaskEvent::ModelsLoaded(Ok((selected, models, hardware))) => {
                    self.models = models;
                    self.selected_model = selected;
                    self.models_loaded = true;
                    self.models_error = None;
                    if hardware.is_some() {
                        self.hardware = hardware;
                    }
                    if self.selected_model.is_empty() {
                        self.show_models = true;
                    }
                }
                TaskEvent::ModelsLoaded(Err(message)) => {
                    self.models_loaded = true;
                    self.models_error = Some(message.clone());
                    self.messages.push(UiMessage::Error(message));
                }
                TaskEvent::DownloadFinished { name, ok, message } => {
                    self.downloading.remove(&name);
                    if ok {
                        self.messages.push(UiMessage::Notice(format!(
                            "{name}：{message}"
                        )));
                    } else {
                        self.messages.push(UiMessage::Error(format!(
                            "下载 {name} 失败：{message}"
                        )));
                    }
                    self.refresh_models();
                }
                TaskEvent::DownloadProgress(map) => {
                    self.progress_inflight = false;
                    let mut newly_completed = false;
                    for model in &mut self.models {
                        if let Some(state) = map.get(&model.name) {
                            if state.status == "completed" && !model.installed {
                                newly_completed = true;
                            }
                            model.download = state.clone();
                        }
                    }
                    // A finished transfer should update "已下载"/"当前使用" too.
                    if newly_completed {
                        self.refresh_models();
                    }
                }
                TaskEvent::DownloadControlDone => {
                    self.last_progress_poll = None;
                    self.refresh_models();
                }
                TaskEvent::AttachmentLoaded { path, result } => {
                    if let Some(item) = self.attachments.iter_mut().find(|a| a.path == path) {
                        match result {
                            Ok(info) => {
                                item.name = info.name.clone();
                                item.status = AttachmentStatus::Ready;
                                item.info = Some(info);
                            }
                            Err(error) => {
                                item.status = AttachmentStatus::Failed(error);
                            }
                        }
                    }
                }
                TaskEvent::UseFinished { name, ok, message } => {
                    if ok {
                        self.messages
                            .push(UiMessage::Notice(format!("{name}：{message}")));
                    } else {
                        self.messages.push(UiMessage::Error(format!(
                            "切换 {name} 失败：{message}"
                        )));
                    }
                    self.refresh_models();
                }
            }
        }
    }

    /// Mirror the composer buffer to `EZHOU_AI_INPUT_FILE` for the optional
    /// Linux X11/IME integration harness (`tests/ai-desktop-ime.sh`). Never
    /// runs unless the environment variable is explicitly set.
    fn dump_input_for_tests(&mut self) {
        let Some(path) = self.input_dump_path.clone() else {
            return;
        };
        if self.last_dumped_input == self.input {
            return;
        }
        self.last_dumped_input = self.input.clone();
        let temporary = path.with_extension("tmp");
        if fs::write(&temporary, &self.input).is_ok() {
            let _ = fs::rename(&temporary, &path);
        }
    }

    fn handle_bridge_event(&mut self, value: Value) {
        let kind = value.get("type").and_then(Value::as_str).unwrap_or("");
        match kind {
            "ready" => {
                self.bridge_ready = true;
                self.bridge_error = None;
                self.status = "本地助手已就绪".to_owned();
                if let Some(hardware) = value.get("hardware") {
                    let parsed = parse_hardware(hardware);
                    if !parsed.summary.is_empty() {
                        self.hardware = Some(parsed);
                    }
                }
                self.send_bridge(json!({"type": "memory"}));
            }
            "memory" => {
                self.memory_loaded = true;
                self.memory_items = value
                    .get("memories")
                    .and_then(Value::as_array)
                    .map(|items| {
                        items
                            .iter()
                            .filter_map(|item| {
                                Some(MemoryItem {
                                    id: item.get("id")?.as_str()?.to_owned(),
                                    text: item.get("text")?.as_str()?.to_owned(),
                                    kind: item
                                        .get("kind")
                                        .and_then(Value::as_str)
                                        .unwrap_or("fact")
                                        .to_owned(),
                                })
                            })
                            .collect()
                    })
                    .unwrap_or_default();
                self.memory_analysis = value
                    .get("analysis")
                    .and_then(|analysis| analysis.get("summary"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                if let Some(enabled) = value.get("enabled").and_then(Value::as_bool) {
                    self.learn_enabled = enabled;
                }
                if let Some(enabled) = value.get("usage_insights").and_then(Value::as_bool) {
                    self.usage_insights = enabled;
                }
            }
            "learning" => {
                if let Some(enabled) = value.get("enabled").and_then(Value::as_bool) {
                    self.learn_enabled = enabled;
                }
                self.messages.push(UiMessage::Notice(if self.learn_enabled {
                    "已开启本地学习：任务与偏好只保存在本机。".to_owned()
                } else {
                    "已关闭本地学习：不再记录新的习惯和任务。".to_owned()
                }));
            }
            "usage_insights" => {
                if let Some(enabled) = value.get("enabled").and_then(Value::as_bool) {
                    self.usage_insights = enabled;
                }
                self.messages.push(UiMessage::Notice(if self.usage_insights {
                    "已开启应用使用统计（仅次数，不含窗口标题或内容）。".to_owned()
                } else {
                    "已关闭应用使用统计。".to_owned()
                }));
            }
            "hardware" => {
                if let Some(hardware) = value.get("hardware") {
                    let parsed = parse_hardware(hardware);
                    if !parsed.summary.is_empty() {
                        self.hardware = Some(parsed);
                    }
                }
            }
            "turn_start" => {
                self.busy = true;
                self.status = "本地模型正在思考…".to_owned();
            }
            "status" => {
                let message = value
                    .get("message")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                if !message.is_empty() {
                    self.status = message.clone();
                    self.messages.push(UiMessage::Notice(message));
                }
            }
            "assistant_partial" => {
                let delta = value.get("delta").and_then(Value::as_str).unwrap_or("");
                if !delta.is_empty() {
                    // Streamed token chunk: append to the message being
                    // generated instead of adding a new bubble per chunk.
                    match self.messages.last_mut() {
                        Some(UiMessage::AssistantPartial(text)) => text.push_str(delta),
                        _ => self
                            .messages
                            .push(UiMessage::AssistantPartial(delta.to_owned())),
                    }
                } else if let Some(content) = value
                    .get("content")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|text| !text.is_empty())
                {
                    self.messages
                        .push(UiMessage::AssistantPartial(content.to_owned()));
                }
            }
            "assistant" => {
                let content = value
                    .get("content")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim()
                    .to_owned();
                if !content.is_empty() {
                    // The final answer replaces the streamed partial text
                    // instead of leaving two copies of the same reply.
                    match self.messages.last_mut() {
                        Some(slot @ UiMessage::AssistantPartial(_)) => {
                            *slot = UiMessage::Assistant(content);
                        }
                        _ => self.messages.push(UiMessage::Assistant(content)),
                    }
                }
            }
            "tool_call" => {
                let id = value
                    .get("id")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                let name = value
                    .get("name")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                let arguments = value
                    .get("arguments")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                self.messages.push(UiMessage::Tool {
                    id,
                    name,
                    arguments,
                    result: None,
                });
            }
            "confirm" => {
                let id = value
                    .get("id")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                let name = value
                    .get("name")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                let arguments = value
                    .get("arguments")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                self.status = "等待你的确认".to_owned();
                self.pending_confirm = Some(ConfirmRequest {
                    id,
                    name,
                    arguments,
                });
            }
            "tool_result" => {
                let id = value
                    .get("id")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                let result = value
                    .get("content")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                for message in &mut self.messages {
                    if let UiMessage::Tool {
                        id: tool_id,
                        result: tool_result,
                        ..
                    } = message
                    {
                        if tool_id == &id {
                            *tool_result = Some(result.clone());
                            break;
                        }
                    }
                }
            }
            "error" => {
                let message = value
                    .get("message")
                    .and_then(Value::as_str)
                    .unwrap_or("未知错误")
                    .to_owned();
                self.messages.push(UiMessage::Error(message));
                self.status = "出现错误".to_owned();
            }
            "turn_end" => {
                self.busy = false;
                self.pending_confirm = None;
                let ok = value.get("ok").and_then(Value::as_bool).unwrap_or(false);
                self.status = if ok {
                    "本轮完成".to_owned()
                } else {
                    "本轮未完成".to_owned()
                };
            }
            "reset_done" => {
                self.busy = false;
                self.status = "对话已清空".to_owned();
            }
            _ => {}
        }
    }

    fn send_user_message(&mut self) -> bool {
        if self.busy || !self.bridge_ready {
            return false;
        }
        let text = self.input.trim().to_owned();
        if text.is_empty() {
            return false;
        }
        let ready_attachments: Vec<(String, String)> = self
            .attachments
            .iter()
            .filter(|item| item.status == AttachmentStatus::Ready)
            .map(|item| (item.path.clone(), item.name.clone()))
            .collect();
        let attachment_paths: Vec<Value> = ready_attachments
            .iter()
            .map(|(path, _)| json!({"path": path}))
            .collect();
        let payload = json!({"type": "user", "text": text, "attachments": attachment_paths});
        if self.send_bridge(payload) {
            let display = if ready_attachments.is_empty() {
                text.clone()
            } else {
                format!(
                    "📎 {}\n{}",
                    ready_attachments
                        .iter()
                        .map(|(_, name)| name.as_str())
                        .collect::<Vec<_>>()
                        .join("、"),
                    text
                )
            };
            self.messages.push(UiMessage::User(display));
            self.input.clear();
            self.attachments.clear();
            self.busy = true;
            self.status = "已发送，等待本地模型…".to_owned();
            true
        } else {
            false
        }
    }

    fn reset_conversation(&mut self) {
        if self.busy {
            return;
        }
        if self.send_bridge(json!({"type": "reset"})) {
            self.messages.clear();
            self.status = "对话已清空".to_owned();
        }
    }

    fn handle_model_action(&mut self, action: ModelAction) {
        match action {
            ModelAction::Refresh => self.refresh_models(),
            ModelAction::Download(name) => self.start_download(name),
            ModelAction::Use(name) => self.use_model(name),
            ModelAction::Pause(name) => self.pause_download(name),
            ModelAction::Cancel(name) => self.cancel_download(name),
        }
    }

    fn header(&mut self, ui: &mut egui::Ui) {
        let p = self.theme.palette();
        let mut open_models = false;
        let mut open_memory = false;
        let mut reconnect = false;
        let mut reset = false;
        let previous_theme = self.theme;
        egui::Panel::top("ezhou-ai-header").show(ui, |ui| {
            ui.add_space(8.0);
            ui.horizontal(|ui| {
                ui.add(egui::Image::new(egui::load::SizedTexture::new(
                    self.logo.id(),
                    egui::vec2(40.0, 40.0),
                )));
                ui.add_space(2.0);
                ui.vertical(|ui| {
                    ui.label(RichText::new(APP_TITLE).size(19.0).strong().color(p.text));
                    ui.label(
                        RichText::new("本地大模型 · 办公文档 · 桌面助手")
                            .size(11.5)
                            .color(p.muted),
                    );
                });
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if accent_button(ui, "模型管理", &p).clicked() {
                        open_models = true;
                    }
                    if ui.button("记忆与学习").clicked() {
                        open_memory = true;
                    }
                    if ui
                        .add_enabled(!self.busy, egui::Button::new("清空对话"))
                        .clicked()
                    {
                        reset = true;
                    }
                    egui::ComboBox::from_id_salt("ezhou-theme-picker")
                        .width(108.0)
                        .selected_text(RichText::new(format!("主题 · {}", self.theme.name())).color(p.text))
                        .show_ui(ui, |ui| {
                            for theme in AppTheme::ALL {
                                ui.selectable_value(
                                    &mut self.theme,
                                    theme,
                                    format!("{} · {}", theme.name(), theme.short()),
                                );
                            }
                        });
                });
            });
            ui.add_space(4.0);
            ui.horizontal_wrapped(|ui| {
                if let Some(hardware) = &self.hardware {
                    let (fg, bg) = if hardware.accelerated {
                        (p.success, p.accent_soft)
                    } else {
                        (p.muted, p.card)
                    };
                    draw_chip(ui, &hardware.summary, fg, bg);
                }
                if !self.selected_model.is_empty() {
                    draw_chip(
                        ui,
                        &format!("当前模型 · {}", self.selected_model),
                        p.text,
                        p.card,
                    );
                }
                if self.learn_enabled {
                    draw_chip(ui, "本地学习已开启", p.muted, p.card);
                }
            });
            if let Some(error) = &self.bridge_error {
                ui.horizontal(|ui| {
                    ui.colored_label(p.danger, error);
                    if ui.button("重新连接").clicked() {
                        reconnect = true;
                    }
                });
            }
            if self.models_loaded && self.selected_model.is_empty() {
                ui.horizontal(|ui| {
                    ui.colored_label(p.warning, "尚未选择本地模型，请先下载并在“模型管理”中选择。");
                    if ui.button("选择模型").clicked() {
                        open_models = true;
                    }
                });
            }
            ui.add_space(6.0);
        });
        if self.theme != previous_theme {
            apply_theme(&self.ctx, self.theme);
            save_theme(self.theme);
        }
        if open_models {
            self.show_models = true;
            self.last_progress_poll = None;
        }
        if open_memory {
            self.show_memory = true;
            self.memory_loaded = false;
            self.send_bridge(json!({"type": "memory"}));
        }
        if reconnect {
            self.start_bridge();
        }
        if reset {
            self.reset_conversation();
        }
    }

    fn model_window(&mut self, ctx: &egui::Context) {
        if !self.show_models {
            return;
        }
        let mut open = self.show_models;
        let mut action: Option<ModelAction> = None;
        let p = self.theme.palette();
        egui::Window::new("模型管理")
            .open(&mut open)
            .collapsible(false)
            .resizable(true)
            .default_width(780.0)
            .min_width(640.0)
            .default_height(600.0)
            .show(ctx, |ui| {
                ui.set_min_width(640.0);
                ui.horizontal_wrapped(|ui| {
                    ui.label(RichText::new("模型下载管理").size(18.0).strong().color(p.text));
                    ui.label(
                        RichText::new("按本机 CPU / 内存 / 显存 / 磁盘自动推荐，所有模型均可自由选择下载")
                            .size(12.0)
                            .color(p.muted),
                    );
                });
                ui.add_space(2.0);
                if let Some(hardware) = &self.hardware {
                    ui.horizontal_wrapped(|ui| {
                        let (fg, bg) = if hardware.accelerated {
                            (p.success, p.accent_soft)
                        } else {
                            (p.text, p.card)
                        };
                        draw_chip(ui, &hardware.summary, fg, bg);
                        ui.label(
                            RichText::new(format!(
                                "{} · {} 线程 · 内存 {} MB · 显存 {} MB",
                                hardware.device, hardware.threads, hardware.memory_mb, hardware.vram_mb
                            ))
                            .size(11.0)
                            .color(p.muted),
                        );
                        if !hardware.reason.is_empty() {
                            ui.label(RichText::new(&hardware.reason).size(11.5).color(p.muted));
                        }
                    });
                }
                if !self.models_loaded {
                    ui.horizontal(|ui| {
                        ui.spinner();
                        ui.label("正在读取硬件与模型列表…");
                    });
                }
                if let Some(error) = &self.models_error {
                    ui.colored_label(p.danger, error);
                    if ui.button("重试").clicked() {
                        action = Some(ModelAction::Refresh);
                    }
                }
                if let Some(memory_mb) = total_memory_mb() {
                    if memory_mb < 6144 {
                        ui.colored_label(
                            p.warning,
                            format!(
                                "本机内存约 {} GB：CPU 虚拟机建议选择 Qwen2.5 0.5B；1.5B/3B 会明显变慢，还可能占满内存。",
                                (memory_mb + 512) / 1024
                            ),
                        );
                    }
                }
                ui.add_space(4.0);
                egui::ScrollArea::vertical()
                    .id_salt("ezhou-model-list")
                    .max_height(430.0)
                    .auto_shrink([false, false])
                    .show(ui, |ui| {
                        for model in &self.models {
                            render_model_card(ui, model, &p, &mut action, self.downloading.contains(&model.name));
                        }
                    });
                ui.add_space(4.0);
                ui.label(
                    RichText::new("下载支持暂停/继续与断点续传；模型只保存在本机，下载后即可离线使用。")
                        .size(11.5)
                        .color(p.muted),
                );
                if let Some(name) = self.downloading.iter().next() {
                    ui.label(
                        RichText::new(format!("正在管理下载任务：{name}"))
                            .size(11.5)
                            .color(p.muted),
                    );
                }
            });
        self.show_models = open;
        if let Some(action) = action {
            self.handle_model_action(action);
        }
    }

    fn chat_panel(&mut self, ui: &mut egui::Ui) {
        let p = self.theme.palette();
        let mut chosen: Option<String> = None;
        let mut open_models = false;
        let selected_model = self.selected_model.clone();
        egui::CentralPanel::default().show(ui, |ui| {
            if self.messages.is_empty() {
                egui::ScrollArea::vertical()
                    .id_salt("ezhou-welcome-scroll")
                    .auto_shrink([false, false])
                    .show(ui, |ui| {
                        ui.vertical_centered(|ui| {
                            ui.add_space(26.0);
                            ui.add(egui::Image::new(egui::load::SizedTexture::new(
                                self.logo.id(),
                                egui::vec2(96.0, 96.0),
                            )));
                            ui.add_space(8.0);
                            ui.label(RichText::new(APP_TITLE).size(25.0).strong().color(p.text));
                            ui.label(
                                RichText::new("本地大模型 · 办公文档 · 桌面操作")
                                    .size(13.5)
                                    .color(p.muted),
                            );
                            ui.add_space(8.0);
                            ui.label(
                                RichText::new(
                                    "可以让我：打开浏览器、生成和编辑表格、处理 Word、读取 PDF、整理文件或执行桌面任务。",
                                )
                                .size(13.0)
                                .color(p.text),
                            );
                            ui.label(
                                RichText::new("所有对话、附件和模型都在本机处理。")
                                    .size(13.0)
                                    .color(p.muted),
                            );
                            ui.add_space(18.0);
                            ui.label(
                                RichText::new("试试这些办公任务")
                                    .size(12.5)
                                    .strong()
                                    .color(p.accent),
                            );
                            ui.add_space(4.0);
                            for task in WELCOME_TASKS {
                                let button = egui::Button::new(
                                    RichText::new(format!("›  {task}")).size(13.5).color(p.text),
                                )
                                .fill(p.card)
                                .stroke(egui::Stroke::new(1.0, p.border))
                                .min_size(egui::vec2(430.0, 34.0));
                                if ui.add_enabled(self.bridge_ready && !self.busy, button).clicked() {
                                    chosen = Some(task.to_owned());
                                }
                            }
                            ui.add_space(12.0);
                            if selected_model.is_empty() && self.models_loaded {
                                if accent_button(ui, "还没有本地模型，去下载一个", &p).clicked() {
                                    open_models = true;
                                }
                            } else if !selected_model.is_empty() {
                                ui.label(
                                    RichText::new(format!(
                                        "当前模型：{}    ·    主题：{}",
                                        selected_model,
                                        self.theme.name()
                                    ))
                                    .size(11.5)
                                    .color(p.muted),
                                );
                            }
                            ui.add_space(8.0);
                        });
                    });
                return;
            }
            egui::ScrollArea::vertical()
                .id_salt("ezhou-chat-scroll")
                .auto_shrink([false, false])
                .stick_to_bottom(true)
                .show(ui, |ui| {
                    ui.add_space(6.0);
                    for message in &self.messages {
                        render_message(ui, &self.logo, message, &p);
                        ui.add_space(10.0);
                    }
                });
        });
        if let Some(task) = chosen {
            self.input = task;
            self.focus_composer = true;
        }
        if open_models {
            self.show_models = true;
        }
    }

    fn composer(&mut self, ui: &mut egui::Ui) {
        let mut send = false;
        let mut composer_response = None;
        let p = self.theme.palette();
        let mut attach_clicked = false;
        let mut remove_path: Option<String> = None;
        egui::Panel::bottom("ezhou-ai-composer").show(ui, |ui| {
            ui.add_space(6.0);
            // The status line (including "thinking" during a model turn) gets
            // its own full-width row above the editor. It used to sit under
            // the send button in the button column, where it was clipped by
            // the window edge and competed with the button for space.
            ui.horizontal(|ui| {
                if self.busy {
                    ui.spinner();
                }
                ui.label(
                    RichText::new(&self.status)
                        .size(12.0)
                        .color(p.muted),
                );
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if !self.hardware.is_none() {
                        if let Some(hardware) = &self.hardware {
                            ui.label(
                                RichText::new(if hardware.accelerated {
                                    "GPU 加速"
                                } else {
                                    "CPU 推理"
                                })
                                .size(11.0)
                                .color(if hardware.accelerated { p.success } else { p.muted }),
                            );
                        }
                    }
                });
            });
            if !self.attachments.is_empty() {
                ui.horizontal_wrapped(|ui| {
                    for item in &self.attachments {
                        let hover = item
                            .info
                            .as_ref()
                            .map(|info| {
                                format!(
                                    "{} · {} 字符{}{}",
                                    info.name,
                                    info.chars,
                                    if info.note.is_empty() {
                                        String::new()
                                    } else {
                                        format!(" · {}", info.note)
                                    },
                                    if info.text.is_empty() {
                                        String::new()
                                    } else {
                                        format!("\n预览：{}", truncate_text(&info.text, 80))
                                    }
                                )
                            })
                            .unwrap_or_default();
                        let (text, color) = match &item.status {
                            AttachmentStatus::Parsing => (
                                format!("{} · 正在解析…", item.name),
                                p.muted,
                            ),
                            AttachmentStatus::Failed(error) => (
                                format!("{} · 解析失败：{}", item.name, truncate_text(error, 60)),
                                p.danger,
                            ),
                            AttachmentStatus::Ready => {
                                let info = item.info.as_ref();
                                let kind = info.map(|i| i.kind.clone()).unwrap_or_default();
                                let chars = info.map(|i| i.chars).unwrap_or(0);
                                let mut label = format!("{} · {} · {} 字符", item.name, kind, chars);
                                if let Some(info) = info {
                                    if let (Some(w), Some(h)) = (info.width, info.height) {
                                        label = format!("{} · {} {}x{} · {} 字符", item.name, kind, w, h, chars);
                                    }
                                }
                                (label, p.text)
                            }
                        };
                        egui::Frame::new()
                            .fill(p.card)
                            .stroke(egui::Stroke::new(1.0, p.border))
                            .corner_radius(10)
                            .inner_margin(egui::Margin::symmetric(8, 3))
                            .show(ui, |ui| {
                                ui.horizontal(|ui| {
                                    let response = ui.label(RichText::new(text).size(11.5).color(color));
                                    if !hover.is_empty() {
                                        response.on_hover_text(hover.clone());
                                    }
                                    if ui.small_button("移除").clicked() {
                                        remove_path = Some(item.path.clone());
                                    }
                                });
                            });
                    }
                });
            }
            ui.add_space(2.0);
            let send_enabled =
                !self.busy && self.bridge_ready && !self.input.trim().is_empty();
            ui.horizontal(|ui| {
                if ui
                    .add_enabled(!self.busy, egui::Button::new("附件"))
                    .on_hover_text("添加图片、PDF、Word、Excel 或文本文件（也可以把文件拖进窗口）")
                    .clicked()
                {
                    attach_clicked = true;
                }
                let edit =
                    composer_text_edit(&mut self.input, (ui.available_width() - 80.0).max(240.0));
                // Keep the field editable while a reply is streaming. Disabling
                // it toggled IME allowed/off every turn, which on X11 made
                // winit replace the XIM context and dropped fcitx5 input after
                // the first committed phrase. A draft can now be prepared
                // while the model is still answering.
                composer_response = Some(ui.add(edit));
                ui.vertical(|ui| {
                    ui.add_space(2.0);
                    if ui
                        .add_enabled(
                            send_enabled,
                            egui::Button::new(RichText::new("发送").color(p.on_accent)).fill(p.accent),
                        )
                        .clicked()
                    {
                        send = true;
                    }
                });
            });
            ui.add_space(4.0);
        });
        if attach_clicked {
            self.show_attach = true;
        }
        if let Some(path) = remove_path {
            self.remove_attachment(&path);
        }
        let submit_shortcut = ui
            .ctx()
            .input(|i| i.modifiers.ctrl && i.key_pressed(egui::Key::Enter));
        if (send || submit_shortcut)
            && !self.busy
            && self.bridge_ready
            && !self.input.trim().is_empty()
            && self.send_user_message()
        {
            // After clicking "发送" the button owns keyboard focus. Return it
            // to the editor so the next question (and its IME composition) can
            // be typed straight away.
            self.focus_composer = true;
        }
        if self.focus_composer {
            if let Some(response) = &composer_response {
                if !response.has_focus() {
                    response.request_focus();
                }
            }
            self.focus_composer = false;
        }
    }

    fn confirmation_window(&mut self, ctx: &egui::Context) {
        let Some(pending) = self.pending_confirm.clone() else {
            return;
        };
        let mut decision = None;
        egui::Window::new("需要你的确认")
            .collapsible(false)
            .resizable(false)
            .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
            .default_width(560.0)
            .show(ctx, |ui| {
                ui.label(
                    RichText::new(format!(
                        "助手请求执行：{}",
                        tool_label(&pending.name)
                    ))
                    .strong(),
                );
                ui.add_space(4.0);
                ui.label(
                    RichText::new("这是会修改文件或执行命令的操作，请检查内容后再允许。")
                        .size(12.0)
                        .color(Color32::from_gray(120)),
                );
                ui.add_space(6.0);
                egui::ScrollArea::vertical()
                    .max_height(260.0)
                    .show(ui, |ui| {
                        let pretty = pretty_json(&pending.arguments);
                        ui.add(
                            egui::Label::new(
                                RichText::new(truncate_text(&pretty, 5000)).monospace(),
                            )
                            .wrap(),
                        );
                    });
                ui.add_space(10.0);
                ui.horizontal(|ui| {
                    if ui.button("允许一次").clicked() {
                        decision = Some(true);
                    }
                    if ui.button("拒绝").clicked() {
                        decision = Some(false);
                    }
                });
            });
        if let Some(approved) = decision {
            self.send_confirm(&pending.id, approved);
        }
    }
    fn memory_window(&mut self, ctx: &egui::Context) {
        if !self.show_memory {
            return;
        }
        let mut open = self.show_memory;
        let p = self.theme.palette();
        let mut toggle_learning: Option<bool> = None;
        let mut toggle_insights: Option<bool> = None;
        let mut forget: Option<String> = None;
        let mut refresh = false;
        egui::Window::new("记忆与学习")
            .open(&mut open)
            .collapsible(false)
            .resizable(true)
            .default_width(620.0)
            .show(ctx, |ui| {
                ui.set_min_width(540.0);
                ui.label(RichText::new("长期记忆").size(17.0).strong().color(p.text));
                ui.label(
                    RichText::new(
                        "AI 会根据对话自动总结你的办公习惯；这些数据只保存在这台电脑上，不会上传云端。",
                    )
                    .size(12.0)
                    .color(p.muted),
                );
                let mut learn = self.learn_enabled;
                if ui
                    .checkbox(&mut learn, "启用本地学习（记录任务、常用应用与长期偏好）")
                    .changed()
                {
                    toggle_learning = Some(learn);
                }
                let mut insights = self.usage_insights;
                if ui
                    .checkbox(
                        &mut insights,
                        "可选：统计 KDE 应用使用次数（仅次数，不读取窗口标题、输入内容或文件）",
                    )
                    .changed()
                {
                    toggle_insights = Some(insights);
                }
                if !insights && !self.usage_insights {
                    ui.label(
                        RichText::new("后台应用使用统计默认关闭，只有你勾选后才读取本机使用次数。")
                            .size(11.0)
                            .color(p.muted),
                    );
                }
                ui.separator();
                ui.horizontal(|ui| {
                    ui.label(RichText::new("自动分析").size(14.0).strong().color(p.text));
                    if ui.button("重新分析").clicked() {
                        refresh = true;
                    }
                });
                if self.memory_analysis.is_empty() {
                    if self.memory_loaded {
                        ui.label(RichText::new("暂无足够数据").color(p.muted));
                    } else {
                        ui.horizontal(|ui| {
                            ui.spinner();
                            ui.label("正在读取记忆…");
                        });
                    }
                } else {
                    ui.add(
                        egui::Label::new(
                            RichText::new(&self.memory_analysis).size(12.5).color(p.text),
                        )
                        .wrap(),
                    );
                }
                ui.add_space(4.0);
                ui.label(
                    RichText::new(format!(
                        "已记住 {} 条（自动去重，最多保留 200 条）",
                        self.memory_items.len()
                    ))
                    .size(12.0)
                    .color(p.muted),
                );
                egui::ScrollArea::vertical()
                    .id_salt("ezhou-memory-list")
                    .max_height(290.0)
                    .show(ui, |ui| {
                        for item in &self.memory_items {
                            egui::Frame::new()
                                .fill(p.card)
                                .stroke(egui::Stroke::new(1.0, p.border))
                                .corner_radius(8)
                                .inner_margin(egui::Margin::symmetric(10, 6))
                                .show(ui, |ui| {
                                    ui.horizontal(|ui| {
                                        ui.vertical(|ui| {
                                            ui.label(
                                                RichText::new(kind_label(&item.kind))
                                                    .size(10.5)
                                                    .color(p.accent),
                                            );
                                            ui.add(
                                                egui::Label::new(
                                                    RichText::new(&item.text)
                                                        .size(12.5)
                                                        .color(p.text),
                                                )
                                                .wrap(),
                                            );
                                        });
                                        ui.with_layout(
                                            egui::Layout::right_to_left(egui::Align::Center),
                                            |ui| {
                                                if ui
                                                    .small_button("忘记")
                                                    .on_hover_text("删除这条记忆")
                                                    .clicked()
                                                {
                                                    forget = Some(item.id.clone());
                                                }
                                            },
                                        );
                                    });
                                });
                            ui.add_space(4.0);
                        }
                        if self.memory_items.is_empty() && self.memory_loaded {
                            ui.label(
                                RichText::new(
                                    "还没有长期记忆。试试说：“以后每周五提醒我提交周报”。",
                                )
                                .size(12.0)
                                .color(p.muted),
                            );
                        }
                    });
                ui.separator();
                ui.label(
                    RichText::new(
                        "隐私说明：记忆只保存在本机 ~/.local/share/ezhou-ai/profile.json（仅本人可读）。可用 ezhou-ai memory export 查看、memory forget --all 或 habits --clear 全部删除；勾选“可选”统计前不会读取任何系统使用记录。",
                    )
                    .size(11.0)
                    .color(p.muted),
                );
            });
        self.show_memory = open;
        if refresh {
            self.send_bridge(json!({"type": "memory"}));
        }
        if let Some(enabled) = toggle_learning {
            self.send_bridge(json!({"type": "set_learning", "enabled": enabled}));
        }
        if let Some(enabled) = toggle_insights {
            self.send_bridge(json!({"type": "set_usage_insights", "enabled": enabled}));
        }
        if let Some(id) = forget {
            self.send_bridge(json!({"type": "forget_memory", "id": id}));
        }
    }

    fn attachment_window(&mut self, ctx: &egui::Context) {
        if !self.show_attach {
            return;
        }
        let mut open = self.show_attach;
        let p = self.theme.palette();
        let mut add = false;
        let mut close_requested = false;
        egui::Window::new("添加附件")
            .open(&mut open)
            .collapsible(false)
            .resizable(false)
            .default_width(480.0)
            .show(ctx, |ui| {
                ui.label(
                    RichText::new("把文件拖进窗口，或在此输入文件路径：")
                        .size(12.5)
                        .color(p.text),
                );
                ui.add(
                    egui::TextEdit::singleline(&mut self.attach_path)
                        .hint_text("/home/user/文档/报告.pdf")
                        .desired_width(f32::INFINITY),
                );
                ui.horizontal(|ui| {
                    if accent_button(ui, "解析并添加", &p).clicked() {
                        add = true;
                    }
                    ui.label(
                        RichText::new("多个路径可每行一个；也可以把文件直接拖进主窗口")
                            .size(11.0)
                            .color(p.muted),
                    );
                });
                ui.separator();
                ui.label(
                    RichText::new(
                        "支持：PDF、Word (.docx)、Excel (.xlsx/.xlsm)、文本/代码/CSV/Markdown，以及 PNG/JPG/BMP/GIF/WEBP 图片（OCR 识别文字）。",
                    )
                    .size(11.5)
                    .color(p.muted),
                );
                ui.label(
                    RichText::new(
                        "每个文件最多提取约 8000 字符，一次最多附加 4 个文件；解析只在本机进行。",
                    )
                    .size(11.5)
                    .color(p.muted),
                );
                if ui.button("取消").clicked() {
                    close_requested = true;
                }
            });
        if close_requested {
            open = false;
        }
        self.show_attach = open;
        if add {
            let raw = self.attach_path.clone();
            let mut added_any = false;
            for part in raw.lines().flat_map(|line| line.split('|')) {
                let trimmed = part.trim().trim_matches('"');
                if !trimmed.is_empty() {
                    self.add_attachment_path(trimmed.to_owned());
                    added_any = true;
                }
            }
            if added_any {
                self.attach_path.clear();
                self.show_attach = false;
            } else {
                self.messages
                    .push(UiMessage::Notice("请输入要附加的文件路径。".to_owned()));
            }
        }
    }
}

impl eframe::App for EzhouAiApp {
    fn logic(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        self.poll_bridge();
        self.poll_tasks();
        self.poll_download_progress();
        self.dump_input_for_tests();

        // Files dropped onto the window become chat attachments; they are
        // parsed in a background thread and never uploaded.
        let dropped: Vec<String> = ctx.input(|input| {
            input
                .raw
                .dropped_files
                .iter()
                .map(|file| file.path().to_string_lossy().to_string())
                .filter(|path| !path.is_empty())
                .collect()
        });
        for path in dropped {
            self.add_attachment_path(path);
        }

        let active_downloads = self.models.iter().any(|m| {
            m.download.status == "downloading" || m.download.status == "verifying"
        }) || !self.downloading.is_empty();
        let parsing = self
            .attachments
            .iter()
            .any(|a| a.status == AttachmentStatus::Parsing);
        if self.busy || active_downloads || self.progress_inflight || parsing || self.show_models {
            ctx.request_repaint_after(Duration::from_millis(if active_downloads || parsing {
                150
            } else {
                250
            }));
        }
    }

    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        // egui 0.38 panels are children of the root `Ui`; the order in which
        // they are added matters. Reserve the header and composer first, then
        // let the conversation take the remaining central space.
        self.header(ui);
        self.composer(ui);
        self.chat_panel(ui);
        self.model_window(ui.ctx());
        self.memory_window(ui.ctx());
        self.attachment_window(ui.ctx());
        self.confirmation_window(ui.ctx());
    }
}

impl Drop for EzhouAiApp {
    fn drop(&mut self) {
        if let Some(mut child) = self.bridge_child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

const WELCOME_TASKS: [&str; 4] = [
    "把本周销售数据整理成一份表格",
    "总结这份 PDF 的要点",
    "帮我写一份本周工作周报",
    "打开浏览器查一下今天的天气",
];

fn accent_button(ui: &mut egui::Ui, text: &str, p: &Palette) -> egui::Response {
    ui.add(
        egui::Button::new(RichText::new(text).color(p.on_accent).strong()).fill(p.accent),
    )
}

fn draw_chip(ui: &mut egui::Ui, text: &str, fg: Color32, bg: Color32) {
    egui::Frame::new()
        .fill(bg)
        .corner_radius(egui::CornerRadius::same(11))
        .inner_margin(egui::Margin::symmetric(8, 3))
        .show(ui, |ui| {
            ui.label(RichText::new(text).size(11.5).color(fg));
        });
}

fn kind_label(kind: &str) -> &str {
    match kind {
        "auto" => "自动记住",
        "manual" => "手动添加",
        "preference" => "偏好",
        "fact" => "事实",
        "habit" => "习惯",
        "profile" => "个人资料",
        other => other,
    }
}

fn human_eta(seconds: Option<f64>) -> String {
    match seconds {
        Some(value) if value.is_finite() && value >= 0.0 => {
            let secs = value.round() as u64;
            if secs < 60 {
                format!("{secs} 秒")
            } else if secs < 3600 {
                format!("{} 分 {} 秒", secs / 60, secs % 60)
            } else {
                format!("{} 小时 {} 分", secs / 3600, (secs % 3600) / 60)
            }
        }
        _ => "计算中…".to_owned(),
    }
}

fn render_model_card(
    ui: &mut egui::Ui,
    model: &ModelInfo,
    p: &Palette,
    action: &mut Option<ModelAction>,
    starting: bool,
) {
    let rec_color = match model.rec_level.as_str() {
        "recommended" => p.success,
        "usable" => p.warning,
        "not_recommended" | "insufficient_disk" => p.danger,
        _ => p.muted,
    };
    egui::Frame::new()
        .fill(p.card)
        .stroke(egui::Stroke::new(1.0, p.border))
        .corner_radius(12)
        .inner_margin(egui::Margin::same(12))
        .show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.horizontal_wrapped(|ui| {
                ui.label(
                    RichText::new(&model.label)
                        .size(14.5)
                        .strong()
                        .color(p.text),
                );
                draw_chip(ui, &model.rec_label, rec_color, p.accent_soft);
                if model.selected {
                    draw_chip(ui, "当前使用", p.success, p.accent_soft);
                } else if model.installed {
                    draw_chip(ui, "已下载", p.success, p.accent_soft);
                }
            });
            ui.label(
                RichText::new(format!(
                    "{} · {}",
                    if model.params.is_empty() {
                        "—"
                    } else {
                        &model.params
                    },
                    model.version
                ))
                .size(11.5)
                .color(p.muted),
            );
            if !model.description.is_empty() {
                ui.add(
                    egui::Label::new(
                        RichText::new(&model.description).size(12.5).color(p.text),
                    )
                    .wrap(),
                );
            }
            ui.label(
                RichText::new(format!(
                    "硬件要求：内存 ≥ {:.1} GB（推荐 {:.1} GB）· 显存 ≥ {} MB · 文件大小 {}",
                    model.min_ram_mb as f64 / 1024.0,
                    model.recommended_ram_mb as f64 / 1024.0,
                    model.min_vram_mb,
                    human_size(model.size)
                ))
                .size(11.5)
                .color(p.muted),
            );
            ui.label(
                RichText::new(format!("本机适配：{} — {}", model.rec_label, model.rec_reason))
                    .size(11.5)
                    .color(rec_color),
            );
            let status = model.download.status.as_str();
            let dl = &model.download;
            if matches!(
                status,
                "downloading" | "verifying" | "paused" | "interrupted" | "error"
            ) {
                let frac = if dl.total > 0 {
                    (dl.downloaded as f64 / dl.total as f64).clamp(0.0, 1.0)
                } else {
                    (dl.percent / 100.0).clamp(0.0, 1.0)
                };
                let bar_text = if status == "verifying" {
                    "正在校验 SHA-256…".to_owned()
                } else {
                    format!(
                        "{:.1}% · {} / {}",
                        dl.percent.clamp(0.0, 100.0),
                        human_size(dl.downloaded),
                        human_size(dl.total)
                    )
                };
                let fill = if matches!(status, "paused" | "interrupted") {
                    p.muted
                } else {
                    p.accent
                };
                ui.add(
                    egui::ProgressBar::new(frac as f32)
                        .desired_width(ui.available_width())
                        .fill(fill)
                        .text(RichText::new(bar_text).size(11.5).color(p.text))
                        .animate(status == "downloading"),
                );
                match status {
                    "downloading" => {
                        ui.label(
                            RichText::new(format!(
                                "已下载 {} / {} · 当前速度 {}/s · 预计剩余 {}",
                                human_size(dl.downloaded),
                                human_size(dl.total),
                                human_size(dl.speed_bps.max(0.0) as u64),
                                human_eta(dl.eta_seconds)
                            ))
                            .size(11.5)
                            .color(p.muted),
                        );
                    }
                    "paused" => {
                        ui.label(
                            RichText::new("已暂停 · 进度已保存，点击“继续下载”将从断点续传")
                                .size(11.5)
                                .color(p.muted),
                        );
                    }
                    "interrupted" => {
                        ui.label(
                            RichText::new("上次下载被中断 · 已保留进度，点击“继续下载”恢复")
                                .size(11.5)
                                .color(p.warning),
                        );
                    }
                    "error" => {
                        ui.label(
                            RichText::new(format!("下载出错：{}", dl.error))
                                .size(11.5)
                                .color(p.danger),
                        );
                    }
                    _ => {}
                }
            }
            ui.add_space(4.0);
            ui.horizontal(|ui| {
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    match status {
                        "downloading" => {
                            if ui.button("取消").clicked() {
                                *action = Some(ModelAction::Cancel(model.name.clone()));
                            }
                            if ui.button("暂停").clicked() {
                                *action = Some(ModelAction::Pause(model.name.clone()));
                            }
                        }
                        "paused" | "interrupted" | "error" => {
                            if ui.button("取消").clicked() {
                                *action = Some(ModelAction::Cancel(model.name.clone()));
                            }
                            if accent_button(ui, "继续下载", p).clicked() {
                                *action = Some(ModelAction::Download(model.name.clone()));
                            }
                        }
                        "verifying" => {
                            ui.spinner();
                            ui.label(
                                RichText::new("校验中…").size(11.5).color(p.muted),
                            );
                        }
                        _ => {
                            if model.installed {
                                if model.selected {
                                    ui.label(
                                        RichText::new("当前正在使用此模型")
                                            .size(12.0)
                                            .color(p.success),
                                    );
                                } else if accent_button(ui, "使用", p).clicked() {
                                    *action = Some(ModelAction::Use(model.name.clone()));
                                }
                            } else if starting {
                                ui.spinner();
                                ui.label(
                                    RichText::new("正在启动下载…").size(11.5).color(p.muted),
                                );
                            } else if ui.button("下载").clicked() {
                                *action = Some(ModelAction::Download(model.name.clone()));
                            }
                        }
                    }
                });
            });
        });
}

fn render_message(
    ui: &mut egui::Ui,
    logo: &egui::TextureHandle,
    message: &UiMessage,
    p: &Palette,
) {
    match message {
        UiMessage::User(text) => {
            ui.with_layout(egui::Layout::right_to_left(egui::Align::TOP), |ui| {
                egui::Frame::new()
                    .fill(p.accent_soft)
                    .stroke(egui::Stroke::new(1.0, p.border))
                    .corner_radius(12)
                    .inner_margin(egui::Margin::symmetric(12, 9))
                    .show(ui, |ui| {
                        ui.set_max_width(620.0);
                        ui.add(
                            egui::Label::new(RichText::new(text).size(15.0).color(p.text))
                                .wrap(),
                        );
                    });
            });
        }
        UiMessage::Assistant(text) => {
            ui.horizontal_top(|ui| {
                ui.add(egui::Image::new(egui::load::SizedTexture::new(
                    logo.id(),
                    egui::vec2(26.0, 26.0),
                )));
                ui.vertical(|ui| {
                    ui.label(
                        RichText::new("鄂州品牌网 AI")
                            .size(12.0)
                            .color(p.accent),
                    );
                    ui.add(
                        egui::Label::new(RichText::new(text).size(15.0).color(p.text))
                            .wrap(),
                    );
                });
            });
        }
        UiMessage::AssistantPartial(text) => {
            ui.horizontal_top(|ui| {
                ui.add(egui::Image::new(egui::load::SizedTexture::new(
                    logo.id(),
                    egui::vec2(26.0, 26.0),
                )));
                ui.vertical(|ui| {
                    ui.horizontal(|ui| {
                        ui.spinner();
                        ui.label(
                            RichText::new("鄂州品牌网 AI · 正在生成…")
                                .size(12.0)
                                .color(p.accent),
                        );
                    });
                    ui.add(
                        egui::Label::new(
                            RichText::new(truncate_text(text, 8000))
                                .size(15.0)
                                .color(p.text),
                        )
                        .wrap(),
                    );
                });
            });
        }
        UiMessage::Tool {
            name,
            arguments,
            result,
            ..
        } => {
            egui::Frame::new()
                .fill(p.card)
                .stroke(egui::Stroke::new(1.0, p.border))
                .corner_radius(10)
                .inner_margin(egui::Margin::same(10))
                .show(ui, |ui| {
                    ui.label(
                        RichText::new(format!("工具 · {}", tool_label(name)))
                            .strong()
                            .color(p.text),
                    );
                    let pretty = pretty_json(arguments);
                    if !pretty.trim().is_empty() {
                        ui.add(
                            egui::Label::new(
                                RichText::new(truncate_text(&pretty, 800))
                                    .monospace()
                                    .size(12.0)
                                    .color(p.muted),
                            )
                            .wrap(),
                        );
                    }
                    match result {
                        Some(result) => {
                            ui.label(
                                RichText::new(format!(
                                    "结果：{}",
                                    truncate_text(result, 1200)
                                ))
                                .size(12.0)
                                .color(p.muted),
                            );
                        }
                        None => {
                            ui.horizontal(|ui| {
                                ui.spinner();
                                ui.label("执行中…");
                            });
                        }
                    }
                });
        }
        UiMessage::Notice(text) => {
            ui.label(RichText::new(text).size(12.0).color(p.muted));
        }
        UiMessage::Error(text) => {
            ui.colored_label(p.danger, text);
        }
    }
}

fn parse_model(value: &Value) -> Option<ModelInfo> {
    let rec = value.get("recommendation").cloned().unwrap_or_else(|| json!({}));
    Some(ModelInfo {
        name: value.get("name")?.as_str()?.to_owned(),
        label: value
            .get("label")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        params: value
            .get("params")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        version: value
            .get("version")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        description: value
            .get("description")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        size: value.get("size").and_then(Value::as_u64).unwrap_or(0),
        installed: value
            .get("installed")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        selected: value
            .get("selected")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        min_ram_mb: value.get("min_ram_mb").and_then(Value::as_u64).unwrap_or(0),
        recommended_ram_mb: value
            .get("recommended_ram_mb")
            .and_then(Value::as_u64)
            .unwrap_or(0),
        min_vram_mb: value.get("min_vram_mb").and_then(Value::as_u64).unwrap_or(0),
        rec_level: rec
            .get("level")
            .and_then(Value::as_str)
            .unwrap_or("unknown")
            .to_owned(),
        rec_label: rec
            .get("label")
            .and_then(Value::as_str)
            .unwrap_or("待评估")
            .to_owned(),
        rec_reason: rec
            .get("reason")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        download: value
            .get("download")
            .map(parse_download)
            .unwrap_or_default(),
    })
}

fn parse_download(value: &Value) -> DownloadInfo {
    DownloadInfo {
        status: value
            .get("status")
            .and_then(Value::as_str)
            .unwrap_or("not_downloaded")
            .to_owned(),
        downloaded: value.get("downloaded").and_then(Value::as_u64).unwrap_or(0),
        total: value.get("total").and_then(Value::as_u64).unwrap_or(0),
        percent: value.get("percent").and_then(Value::as_f64).unwrap_or(0.0),
        speed_bps: value.get("speed_bps").and_then(Value::as_f64).unwrap_or(0.0),
        eta_seconds: value.get("eta_seconds").and_then(Value::as_f64),
        error: value
            .get("error")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
    }
}

fn parse_hardware(value: &Value) -> HardwareInfo {
    HardwareInfo {
        backend: value
            .get("backend")
            .and_then(Value::as_str)
            .unwrap_or("cpu")
            .to_owned(),
        accelerated: value
            .get("accelerated")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        summary: value
            .get("summary")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        reason: value
            .get("reason")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        device: value
            .get("device")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        threads: value.get("threads").and_then(Value::as_u64).unwrap_or(0),
        memory_mb: value.get("memory_mb").and_then(Value::as_u64).unwrap_or(0),
        vram_mb: value.get("vram_mb").and_then(Value::as_u64).unwrap_or(0),
    }
}

fn parse_attachment(path: &str, value: &Value) -> Result<AttachmentInfo, String> {
    let name = value
        .get("name")
        .and_then(Value::as_str)
        .map(str::to_owned)
        .unwrap_or_else(|| {
            PathBuf::from(path)
                .file_name()
                .map(|part| part.to_string_lossy().to_string())
                .unwrap_or_else(|| path.to_owned())
        });
    Ok(AttachmentInfo {
        name,
        kind: value
            .get("kind")
            .and_then(Value::as_str)
            .unwrap_or("text")
            .to_owned(),
        chars: value.get("chars").and_then(Value::as_u64).unwrap_or(0) as usize,
        width: value.get("width").and_then(Value::as_u64),
        height: value.get("height").and_then(Value::as_u64),
        note: value
            .get("note")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        text: value
            .get("text")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
    })
}

fn tool_label(name: &str) -> &str {
    match name {
        "open_url" => "打开网页",
        "open_app" => "打开应用",
        "open_file" => "打开文件",
        "run_shell" => "执行命令",
        "list_dir" => "查看目录",
        "read_file" => "读取文件",
        "write_file" => "写入文件",
        "spreadsheet_create" => "创建电子表格",
        "spreadsheet_read" => "读取电子表格",
        "spreadsheet_append" => "追加电子表格",
        "spreadsheet_set" => "修改电子表格",
        "docx_read" => "读取 Word 文档",
        "docx_write" => "生成 Word 文档",
        "pdf_read" => "读取 PDF",
        "notify" => "显示通知",
        "save_preference" => "记住长期偏好",
        "save_memory" => "记住长期记忆",
        "recall_memories" => "回忆长期记忆",
        other => other,
    }
}

fn pretty_json(raw: &str) -> String {
    serde_json::from_str::<Value>(raw)
        .ok()
        .and_then(|value| serde_json::to_string_pretty(&value).ok())
        .unwrap_or_else(|| raw.to_owned())
}

fn truncate_text(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        text.to_owned()
    } else {
        let mut result: String = text.chars().take(max).collect();
        result.push('…');
        result
    }
}

fn tail_text(text: &str, max: usize) -> String {
    let text = text.trim();
    if text.chars().count() <= max {
        text.to_owned()
    } else {
        let skip = text.chars().count() - max;
        let mut result: String = text.chars().skip(skip).collect();
        result.insert(0, '…');
        result
    }
}

fn human_size(bytes: u64) -> String {
    let bytes = bytes as f64;
    if bytes >= 1_000_000_000.0 {
        format!("{:.2} GB", bytes / 1_000_000_000.0)
    } else if bytes >= 1_000_000.0 {
        format!("{:.1} MB", bytes / 1_000_000.0)
    } else {
        format!("{} B", bytes as u64)
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn composer_accepts_full_text_and_repeated_ime_input() {
        super::run_composer_self_test().expect("composer input regression checks");
    }

    #[test]
    fn four_themes_meet_contrast_targets_and_apply_cleanly() {
        super::theme_self_test().expect("theme contrast/application checks");
    }

    #[test]
    fn model_download_and_hardware_json_parse_into_ui_models() {
        let model = super::parse_model(&serde_json::json!({
            "name": "tiny",
            "label": "Tiny",
            "params": "0.5B",
            "version": "v1 · Q4",
            "description": "desc",
            "size": 1234,
            "installed": false,
            "selected": true,
            "min_ram_mb": 2800,
            "recommended_ram_mb": 4096,
            "min_vram_mb": 1024,
            "recommendation": {"level": "usable", "label": "可用", "reason": "ok"},
            "download": {
                "status": "paused",
                "downloaded": 512,
                "total": 1234,
                "percent": 41.49,
                "speed_bps": 0.0,
                "eta_seconds": null,
                "error": ""
            }
        }))
        .expect("model parses");
        assert_eq!(model.rec_level, "usable");
        assert_eq!(model.recommended_ram_mb, 4096);
        assert_eq!(model.download.status, "paused");
        assert_eq!(model.download.downloaded, 512);
        assert_eq!(model.download.percent, 41.49);
        let hardware = super::parse_hardware(&serde_json::json!({
            "backend": "vulkan",
            "accelerated": true,
            "summary": "GPU 加速 · Vulkan · AMD",
            "device": "AMD",
            "threads": 8,
            "memory_mb": 16000,
            "vram_mb": 8192,
            "reason": "自动检测到可用 GPU"
        }));
        assert!(hardware.accelerated);
        assert_eq!(hardware.vram_mb, 8192);
        assert_eq!(hardware.backend, "vulkan");
        let attachment = super::parse_attachment(
            "/tmp/report.pdf",
            &serde_json::json!({"name": "report.pdf", "kind": "pdf", "chars": 12, "text": "hello"}),
        )
        .expect("attachment parses");
        assert_eq!(attachment.kind, "pdf");
        assert_eq!(attachment.chars, 12);
    }
}
