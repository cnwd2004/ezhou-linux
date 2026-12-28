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
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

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
    user_bubble: Color32,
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
                user_bubble: c(46, 50, 68),
                on_accent: c(255, 255, 255),
                border: c(51, 54, 62),
                input_bg: c(17, 19, 23),
                selection: c(64, 52, 51),
                success: c(76, 195, 138),
                warning: c(224, 168, 79),
                danger: c(240, 106, 106),
            },
            AppTheme::Dawn => Palette {
                bg: c(244, 246, 249),
                panel: c(255, 255, 255),
                card: c(255, 255, 255),
                card_hover: c(241, 244, 248),
                text: c(28, 32, 38),
                muted: c(106, 114, 125),
                accent: c(205, 68, 45),
                accent_soft: c(253, 240, 236),
                user_bubble: c(238, 240, 251),
                on_accent: c(255, 255, 255),
                border: c(221, 226, 233),
                input_bg: c(255, 255, 255),
                selection: c(251, 226, 219),
                success: c(24, 128, 82),
                warning: c(154, 95, 14),
                danger: c(180, 45, 45),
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
                user_bubble: c(34, 52, 74),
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
                user_bubble: c(32, 54, 48),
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
        style.interaction.selectable_labels = true;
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

/// Remember only the chosen colour theme (invisible plumbing; the Settings
/// window is the single user-facing place for it). Default is always white.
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
        .unwrap_or(AppTheme::Dawn)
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
        .hint_text("输入问题，可上传 PDF、Word、Excel、图片或代码文件…")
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

fn load_user_avatar_rgba() -> (Vec<u8>, u32, u32) {
    let image = image::load_from_memory(include_bytes!(
        "../../../branding/generated/user-avatar.png"
    ))
    .expect("embedded user avatar is valid PNG")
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
    image_selected: bool,
    min_ram_mb: u64,
    recommended_ram_mb: u64,
    min_vram_mb: u64,
    rec_level: String,
    rec_label: String,
    rec_reason: String,
    category: String,
    category_label: String,
    runnable: bool,
    discovered: bool,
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

#[derive(Clone, Default)]
struct ImageEngineInfo {
    installed: bool,
    backend: String,
    reason: String,
    version: String,
}

#[derive(Clone, Default)]
struct ImageResult {
    path: String,
    width: u32,
    height: u32,
    steps: u32,
    elapsed: f64,
    backend: String,
}

#[derive(Clone, Default)]
struct CatalogInfo {
    version: String,
    source: String,
    from_cache: bool,
    error: String,
    updated: bool,
    available: bool,
    discovered: u64,
}

#[derive(Clone, Default)]
struct KnowledgeItem {
    id: String,
    name: String,
    kind: String,
    chars: usize,
    chunks: usize,
}

#[derive(Clone, Default)]
struct Conversation {
    id: String,
    title: String,
    created_at: i64,
    updated_at: i64,
    messages: Vec<UiMessage>,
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

#[derive(Clone)]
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
    Notice(String, Option<Instant>),
    Error(String),
}

enum ModelAction {
    Refresh,
    Download(String),
    Use(String),
    UseImage(String),
    Pause(String),
    Cancel(String),
}

enum TaskEvent {
    ModelsLoaded(
        Result<
            (
                String,
                Vec<ModelInfo>,
                Option<HardwareInfo>,
                CatalogInfo,
                String,
                ImageEngineInfo,
            ),
            String,
        >,
    ),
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
    KnowledgeLoaded(Result<Vec<KnowledgeItem>, String>),
    KnowledgeAdded(Result<String, String>),
    ImageGenerated(Result<ImageResult, String>),
    ImageUseFinished {
        name: String,
        ok: bool,
        message: String,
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
    status_changed_at: Instant,
    last_status_seen: String,
    pending_confirm: Option<ConfirmRequest>,
    models: Vec<ModelInfo>,
    selected_model: String,
    models_loaded: bool,
    models_refreshing: bool,
    models_error: Option<String>,
    show_models: bool,
    model_category_filter: String,
    downloading: HashSet<String>,
    progress_inflight: bool,
    last_progress_poll: Option<Instant>,
    hardware: Option<HardwareInfo>,
    theme: AppTheme,
    user_avatar: egui::TextureHandle,
    show_settings: bool,
    image_engine: ImageEngineInfo,
    image_model: String,
    show_image_gen: bool,
    image_prompt: String,
    image_width: u32,
    image_height: u32,
    image_steps: u32,
    image_busy: bool,
    image_result: Option<ImageResult>,
    image_texture: Option<egui::TextureHandle>,
    show_knowledge: bool,
    knowledge_items: Vec<KnowledgeItem>,
    knowledge_loaded: bool,
    knowledge_loading: bool,
    knowledge_error: Option<String>,
    knowledge_input: String,
    history_filter: String,
    show_history: bool,
    conversations: Vec<Conversation>,
    current_conversation: String,
    catalog: CatalogInfo,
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
        let (avatar_rgba, avatar_w, avatar_h) = load_user_avatar_rgba();
        let avatar_image = egui::ColorImage::from_rgba_unmultiplied(
            [avatar_w as usize, avatar_h as usize],
            &avatar_rgba,
        );
        let user_avatar = cc.egui_ctx.load_texture(
            "ezhou-user-avatar",
            avatar_image,
            egui::TextureOptions::LINEAR,
        );
        let (task_tx, task_rx) = mpsc::channel();
        let mut conversations = load_conversations();
        if conversations.is_empty() {
            conversations.push(new_empty_conversation());
        }
        conversations.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
        let current_conversation = conversations[0].id.clone();
        let messages = conversations[0].messages.clone();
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
            messages,
            input: String::new(),
            // Opening the assistant should put the caret straight into the
            // composer (and set up the IME context before the user types).
            focus_composer: true,
            input_dump_path,
            last_dumped_input: String::new(),
            busy: false,
            status: "正在连接本地助手…".to_owned(),
            status_changed_at: Instant::now(),
            last_status_seen: String::new(),
            pending_confirm: None,
            models: Vec::new(),
            selected_model: String::new(),
            models_loaded: false,
            models_refreshing: false,
            models_error: None,
            show_models: false,
            model_category_filter: "all".to_owned(),
            downloading: HashSet::new(),
            progress_inflight: false,
            last_progress_poll: None,
            hardware: None,
            theme,
            user_avatar,
            show_settings: false,
            image_engine: ImageEngineInfo::default(),
            image_model: String::new(),
            show_image_gen: false,
            image_prompt: String::new(),
            image_width: 512,
            image_height: 512,
            image_steps: 8,
            image_busy: false,
            image_result: None,
            image_texture: None,
            show_knowledge: false,
            knowledge_items: Vec::new(),
            knowledge_loaded: false,
            knowledge_loading: false,
            knowledge_error: None,
            knowledge_input: String::new(),
            history_filter: String::new(),
            show_history: false,
            conversations,
            current_conversation,
            catalog: CatalogInfo::default(),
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

    fn fetch_models(&mut self, force: bool) {
        if self.models_refreshing {
            return;
        }
        self.models_refreshing = true;
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        self.models_error = None;
        thread::spawn(move || {
            let mut args = vec!["models", "--json"];
            if force {
                args.push("--refresh");
            } else {
                // Never block the desktop's startup on a remote catalog or
                // discovery request.  The shipped seed catalog + last cache
                // are enough to list models instantly; "检查更新" performs the
                // explicit network refresh in the background.
                args.push("--offline");
            }
            let result = Command::new(ai_bin())
                .args(&args)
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
                        let catalog = value
                            .get("catalog")
                            .map(parse_catalog)
                            .unwrap_or_default();
                        let models = value
                            .get("models")
                            .and_then(Value::as_array)
                            .map(|items| items.iter().filter_map(parse_model).collect())
                            .unwrap_or_default();
                        let image_model = value
                            .get("image_model")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_owned();
                        let image_engine = value
                            .get("image_engine")
                            .map(parse_image_engine)
                            .unwrap_or_default();
                        TaskEvent::ModelsLoaded(Ok((
                            selected,
                            models,
                            hardware,
                            catalog,
                            image_model,
                            image_engine,
                        )))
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

    fn refresh_models(&mut self) {
        self.fetch_models(false);
    }

    fn refresh_catalog(&mut self) {
        self.fetch_models(true);
    }

    fn start_download(&mut self, name: String) {
        if self.downloading.contains(&name) {
            return;
        }
        self.downloading.insert(name.clone());
        self.messages.push(notice(format!(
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
                Ok(output) if output.status.success() => {
                    let stdout = String::from_utf8_lossy(&output.stdout);
                    let message = if stdout.contains("STATUS:paused") {
                        "已暂停下载，可稍后继续。".to_owned()
                    } else if stdout.contains("STATUS:cancelled") {
                        "已取消下载。".to_owned()
                    } else if stdout.contains("SELECTED:image") {
                        "模型下载完成，已设为绘图模型。".to_owned()
                    } else if stdout.contains("SELECTED:none") {
                        "模型下载完成（该类别暂不支持作为对话模型运行）。".to_owned()
                    } else {
                        "模型下载完成，已设为当前模型。".to_owned()
                    };
                    TaskEvent::DownloadFinished { name, ok: true, message }
                }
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

    /// Poll persisted download state while a transfer is active.  Do not spawn
    /// a Python process every 600 ms merely because the model manager is open:
    /// that idle polling was a measurable CPU/process churn source.
    fn poll_download_progress(&mut self) {
        let active = self
            .models
            .iter()
            .any(|m| m.download.status == "downloading" || m.download.status == "verifying")
            || !self.downloading.is_empty();
        if !active || self.progress_inflight {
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
                .push(notice("一次最多附加 4 个文件。".to_owned()));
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
            .push(notice(format!("正在切换到模型 {name}…")));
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

    fn load_image_texture(&mut self, path: &str) {
        let Ok(bytes) = fs::read(path) else {
            return;
        };
        let Ok(image) = image::load_from_memory(&bytes) else {
            return;
        };
        let rgba = image.to_rgba8();
        let size = [rgba.width() as usize, rgba.height() as usize];
        let color_image = egui::ColorImage::from_rgba_unmultiplied(size, rgba.as_raw());
        self.image_texture = Some(self.ctx.load_texture(
            "ezhou-generated-image",
            color_image,
            egui::TextureOptions::LINEAR,
        ));
    }

    fn use_image_model(&mut self, name: String) {
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let output = Command::new(ai_bin())
                .args(["image", "use", name.as_str()])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let (ok, message) = match output {
                Ok(output) if output.status.success() => (true, "已设为绘图模型".to_owned()),
                Ok(output) => (false, tail_text(&String::from_utf8_lossy(&output.stderr), 500)),
                Err(err) => (false, format!("无法运行 image use 命令：{err}")),
            };
            let _ = tx.send(TaskEvent::ImageUseFinished { name, ok, message });
            ctx.request_repaint();
        });
    }

    fn start_image_generation(&mut self) {
        if self.image_busy {
            return;
        }
        let prompt = self.image_prompt.trim().to_owned();
        if prompt.is_empty() {
            return;
        }
        self.image_busy = true;
        let width = self.image_width;
        let height = self.image_height;
        let steps = self.image_steps;
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let output = Command::new(ai_bin())
                .args([
                    "image",
                    "generate",
                    "--json",
                    "--width",
                    &width.to_string(),
                    "--height",
                    &height.to_string(),
                    "--steps",
                    &steps.to_string(),
                    "--",
                    prompt.as_str(),
                ])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let result = match output {
                Ok(output) => {
                    let parsed = serde_json::from_slice::<Value>(&output.stdout).ok();
                    match parsed {
                        Some(value) if value.get("ok").and_then(Value::as_bool) == Some(true) => {
                            Ok(ImageResult {
                                path: value
                                    .get("path")
                                    .and_then(Value::as_str)
                                    .unwrap_or("")
                                    .to_owned(),
                                width: value.get("width").and_then(Value::as_u64).unwrap_or(0) as u32,
                                height: value.get("height").and_then(Value::as_u64).unwrap_or(0) as u32,
                                steps: value.get("steps").and_then(Value::as_u64).unwrap_or(0) as u32,
                                elapsed: value.get("elapsed").and_then(Value::as_f64).unwrap_or(0.0),
                                backend: value
                                    .get("backend")
                                    .and_then(Value::as_str)
                                    .unwrap_or("")
                                    .to_owned(),
                            })
                        }
                        Some(value) => Err(value
                            .get("error")
                            .and_then(Value::as_str)
                            .unwrap_or("未知错误")
                            .to_owned()),
                        None => Err(format!(
                            "图像引擎没有返回结果：{}",
                            tail_text(&String::from_utf8_lossy(&output.stderr), 300)
                        )),
                    }
                }
                Err(err) => Err(format!("无法运行图像生成命令：{err}")),
            };
            let _ = tx.send(TaskEvent::ImageGenerated(result));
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
                TaskEvent::ModelsLoaded(Ok((
                    selected,
                    models,
                    hardware,
                    catalog,
                    image_model,
                    image_engine,
                ))) => {
                    self.models = models;
                    self.selected_model = selected;
                    self.models_loaded = true;
                    self.models_refreshing = false;
                    self.models_error = None;
                    self.catalog = catalog;
                    self.image_model = image_model;
                    self.image_engine = image_engine;
                    if hardware.is_some() {
                        self.hardware = hardware;
                    }
                    if self.selected_model.is_empty() {
                        self.show_models = true;
                    }
                }
                TaskEvent::ModelsLoaded(Err(message)) => {
                    self.models_loaded = true;
                    self.models_refreshing = false;
                    self.models_error = Some(message.clone());
                    self.messages.push(UiMessage::Error(message));
                }
                TaskEvent::DownloadFinished { name, ok, message } => {
                    self.downloading.remove(&name);
                    if ok {
                        self.messages.push(notice(format!(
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
                TaskEvent::KnowledgeLoaded(result) => {
                    self.knowledge_loading = false;
                    match result {
                        Ok(items) => {
                            self.knowledge_items = items;
                            self.knowledge_loaded = true;
                            self.knowledge_error = None;
                        }
                        Err(error) => self.knowledge_error = Some(error),
                    }
                }
                TaskEvent::KnowledgeAdded(result) => {
                    match result {
                        Ok(message) => self.messages.push(notice(message)),
                        Err(error) => self
                            .messages
                            .push(UiMessage::Error(format!("知识库：{error}"))),
                    }
                    self.refresh_knowledge();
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
                TaskEvent::ImageGenerated(result) => {
                    self.image_busy = false;
                    match result {
                        Ok(image) => {
                            self.messages.push(notice(format!(
                                "图片已生成：{}（{}×{}，{} 步，{}，{:.0} 秒）",
                                image.path, image.width, image.height, image.steps, image.backend, image.elapsed
                            )));
                            self.load_image_texture(&image.path);
                            self.image_result = Some(image);
                        }
                        Err(error) => {
                            self.messages.push(UiMessage::Error(format!("图片生成失败：{error}")));
                        }
                    }
                }
                TaskEvent::ImageUseFinished { name, ok, message } => {
                    if ok {
                        self.image_model = name.clone();
                        self.messages.push(notice(format!("已设为绘图模型：{name}")));
                    } else {
                        self.messages.push(UiMessage::Error(format!("设置绘图模型失败：{message}")));
                    }
                    self.refresh_models();
                }
                TaskEvent::UseFinished { name, ok, message } => {
                    if ok {
                        self.messages
                            .push(notice(format!("{name}：{message}")));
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
                let context = self.context_messages();
                self.send_bridge(json!({"type": "load", "messages": context}));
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
                    self.messages.push(notice(message));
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
                self.persist_conversations();
            }
            "reset_done" => {
                self.busy = false;
                self.status = "新对话".to_owned();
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
                    "[附件] {}\n{}",
                    ready_attachments
                        .iter()
                        .map(|(_, name)| name.as_str())
                        .collect::<Vec<_>>()
                        .join("、"),
                    text
                )
            };
            self.messages.push(UiMessage::User(display));
            let untitled = self
                .conversations
                .iter()
                .find(|item| item.id == self.current_conversation)
                .map(|item| item.title.is_empty() || item.title == "新对话")
                .unwrap_or(true);
            if untitled {
                let title = title_from_prompt(&text);
                if let Some(item) = self
                    .conversations
                    .iter_mut()
                    .find(|item| item.id == self.current_conversation)
                {
                    item.title = title;
                }
            }
            self.input.clear();
            self.attachments.clear();
            self.busy = true;
            self.status = "已发送，等待本地模型…".to_owned();
            self.persist_conversations();
            true
        } else {
            false
        }
    }

    fn handle_model_action(&mut self, action: ModelAction) {
        match action {
            ModelAction::Refresh => self.refresh_catalog(),
            ModelAction::Download(name) => self.start_download(name),
            ModelAction::Use(name) => self.use_model(name),
            ModelAction::UseImage(name) => self.use_image_model(name),
            ModelAction::Pause(name) => self.pause_download(name),
            ModelAction::Cancel(name) => self.cancel_download(name),
        }
    }

    fn sidebar(&mut self, ui: &mut egui::Ui) {
        let p = self.theme.palette();
        let mut new_chat = false;
        let mut open_models = false;
        let mut open_settings = false;
        let mut open_knowledge = false;
        let mut switch: Option<String> = None;
        let mut delete: Option<String> = None;
        egui::Panel::left("ezhou-ai-sidebar")
            .resizable(false)
            .exact_size(236.0)
            .frame(egui::Frame::new().fill(p.bg).inner_margin(egui::Margin::symmetric(12, 12)))
            .show(ui, |ui| {
                ui.horizontal(|ui| {
                    ui.add(egui::Image::new(logo_texture(&self.logo, 22.0)));
                    ui.add_space(4.0);
                    ui.label(RichText::new("本地AI").size(18.0).strong().color(p.text));
                });
                ui.add_space(10.0);
                let new_button = egui::Button::new(
                    RichText::new("＋  新建对话").size(14.5).strong().color(p.text),
                )
                .fill(p.panel)
                .stroke(egui::Stroke::new(1.0, p.border))
                .corner_radius(18)
                .min_size(egui::vec2(212.0, 36.0));
                if ui.add(new_button).clicked() {
                    new_chat = true;
                }
                ui.add_space(8.0);
                ui.add(
                    egui::TextEdit::singleline(&mut self.history_filter)
                        .hint_text("搜索对话")
                        .desired_width(f32::INFINITY)
                        .margin(egui::Margin::symmetric(12, 8)),
                );
                ui.add_space(8.0);
                let filter = self.history_filter.trim().to_lowercase();
                let now = now_epoch();
                let list_height = (ui.available_height() - 46.0).max(120.0);
                egui::ScrollArea::vertical()
                    .id_salt("ezhou-sidebar-history")
                    .max_height(list_height)
                    .auto_shrink([false, false])
                    .show(ui, |ui| {
                        for group in ["今天", "更早"] {
                            let mut shown_any = false;
                            for conversation in &self.conversations {
                                let recent = now - conversation.updated_at < 86400;
                                if (group == "今天") != recent {
                                    continue;
                                }
                                if !filter.is_empty()
                                    && !conversation.title.to_lowercase().contains(&filter)
                                {
                                    continue;
                                }
                                if !shown_any {
                                    ui.add_space(2.0);
                                    ui.label(RichText::new(group).size(11.0).color(p.muted));
                                    ui.add_space(2.0);
                                    shown_any = true;
                                }
                                let is_current = conversation.id == self.current_conversation;
                                ui.horizontal(|ui| {
                                    let label = format!("▤  {}", conversation.title);
                                    let color = if is_current { p.accent } else { p.text };
                                    let button =
                                        egui::Button::new(RichText::new(label).size(13.0).color(color))
                                            .fill(if is_current { p.accent_soft } else { p.bg })
                                            .stroke(egui::Stroke::NONE)
                                            .corner_radius(10)
                                            .min_size(egui::vec2((ui.available_width() - 24.0).max(80.0), 30.0));
                                    if ui.add(button).clicked() {
                                        switch = Some(conversation.id.clone());
                                    }
                                    if ui
                                        .add(
                                            egui::Button::new(
                                                RichText::new("×").size(12.0).color(p.muted),
                                            )
                                            .frame(false),
                                        )
                                        .on_hover_text("删除对话")
                                        .clicked()
                                    {
                                        delete = Some(conversation.id.clone());
                                    }
                                });
                            }
                        }
                        if self.conversations.is_empty() {
                            ui.label(RichText::new("暂无对话").size(12.0).color(p.muted));
                        }
                    });
                ui.with_layout(egui::Layout::bottom_up(egui::Align::LEFT), |ui| {
                    ui.horizontal(|ui| {
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("知识库").size(12.0).color(p.muted),
                                )
                                .frame(false),
                            )
                            .clicked()
                        {
                            open_knowledge = true;
                        }
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("模型管理").size(12.0).color(p.muted),
                                )
                                .frame(false),
                            )
                            .clicked()
                        {
                            open_models = true;
                        }
                        if ui
                            .add(
                                egui::Button::new(RichText::new("设置").size(12.0).color(p.muted))
                                    .frame(false),
                            )
                            .clicked()
                        {
                            open_settings = true;
                        }
                    });
                });
            });
        if new_chat {
            self.start_new_conversation();
        }
        if let Some(id) = switch {
            self.switch_conversation(&id);
        }
        if let Some(id) = delete {
            self.delete_conversation(&id);
        }
        if open_models {
            self.show_models = true;
            self.last_progress_poll = None;
        }
        if open_settings {
            self.show_settings = true;
        }
        if open_knowledge {
            self.show_knowledge = true;
        }
    }

    fn top_bar(&mut self, ui: &mut egui::Ui) {
        let p = self.theme.palette();
        let mut open_models = false;
        let mut open_settings = false;
        let title = self
            .conversations
            .iter()
            .find(|item| item.id == self.current_conversation)
            .map(|item| item.title.clone())
            .unwrap_or_else(|| "新对话".to_owned());
        let selected = self.selected_model.clone();
        egui::Panel::top("ezhou-ai-topbar")
            .frame(egui::Frame::new().fill(p.panel).inner_margin(egui::Margin::symmetric(20, 10)))
            .show(ui, |ui| {
                ui.horizontal(|ui| {
                    ui.label(RichText::new(title).size(17.0).strong().color(p.text));
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui
                            .add(
                                egui::Button::new(RichText::new("···").size(16.0).color(p.muted))
                                    .frame(false),
                            )
                            .on_hover_text("设置")
                            .clicked()
                        {
                            open_settings = true;
                        }
                        let label = if selected.is_empty() {
                            "选择模型".to_owned()
                        } else {
                            selected.clone()
                        };
                        let button = egui::Button::new(
                            RichText::new(format!("{}  ⌄", label))
                                .size(12.5)
                                .color(p.accent),
                        )
                        .fill(p.accent_soft)
                        .corner_radius(15);
                        if ui.add(button).clicked() {
                            open_models = true;
                        }
                    });
                });
            });
        if open_models {
            self.show_models = true;
            self.last_progress_poll = None;
        }
        if open_settings {
            self.show_settings = true;
        }
    }

    fn settings_window(&mut self, ctx: &egui::Context) {
        if !self.show_settings {
            return;
        }
        let mut open = self.show_settings;
        let mut chosen: Option<AppTheme> = None;
        let p = self.theme.palette();
        egui::Window::new("设置")
            .open(&mut open)
            .collapsible(false)
            .resizable(false)
            .default_width(380.0)
            .show(ctx, |ui| {
                ui.label(RichText::new("外观主题").size(14.0).strong().color(p.text));
                ui.label(
                    RichText::new("默认白色极简，选择后立即生效并记住。")
                        .size(11.5)
                        .color(p.muted),
                );
                ui.add_space(4.0);
                for theme in AppTheme::ALL {
                    let selected = self.theme == theme;
                    let label = format!(
                        "{}{} · {}",
                        if selected { "● " } else { "○ " },
                        theme.name(),
                        theme.short()
                    );
                    let button = egui::Button::new(RichText::new(label).color(p.text))
                        .fill(if selected { p.accent_soft } else { p.card })
                        .min_size(egui::vec2(300.0, 30.0));
                    if ui.add(button).clicked() {
                        chosen = Some(theme);
                    }
                }
                ui.add_space(6.0);
                ui.label(
                    RichText::new("对话历史、本地记忆与学习均为自动运行，无需设置。")
                        .size(11.0)
                        .color(p.muted),
                );
            });
        self.show_settings = open;
        if let Some(theme) = chosen {
            if theme != self.theme {
                self.theme = theme;
                apply_theme(&self.ctx, theme);
                save_theme(theme);
            }
        }
    }

    fn refresh_knowledge(&mut self) {
        self.knowledge_loading = true;
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let output = Command::new(ai_bin())
                .args(["knowledge", "list", "--json"])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let result = match output {
                Ok(output) if output.status.success() => {
                    match serde_json::from_slice::<Value>(&output.stdout) {
                        Ok(value) => Ok(value
                            .get("documents")
                            .and_then(Value::as_array)
                            .map(|items| items.iter().filter_map(parse_knowledge).collect())
                            .unwrap_or_default()),
                        Err(err) => Err(format!("无法解析知识库列表：{err}")),
                    }
                }
                Ok(output) => Err(tail_text(
                    &String::from_utf8_lossy(&output.stderr),
                    300,
                )),
                Err(err) => Err(format!("无法运行知识库命令：{err}")),
            };
            let _ = tx.send(TaskEvent::KnowledgeLoaded(result));
            ctx.request_repaint();
        });
    }

    fn add_knowledge_path(&mut self, raw: &str) {
        let path = raw.trim().trim_matches('"').to_owned();
        if path.is_empty() {
            return;
        }
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let output = Command::new(ai_bin())
                .args(["knowledge", "add", path.as_str(), "--json"])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let result = match output {
                Ok(output) if output.status.success() => {
                    match serde_json::from_slice::<Value>(&output.stdout) {
                        Ok(value) => {
                            let added = value
                                .get("added")
                                .and_then(Value::as_array)
                                .map(|items| {
                                    items
                                        .iter()
                                        .filter_map(|item| item.get("name").and_then(Value::as_str))
                                        .collect::<Vec<_>>()
                                        .join("、")
                                })
                                .unwrap_or_default();
                            let errors = value
                                .get("errors")
                                .and_then(Value::as_array)
                                .map(|items| {
                                    items
                                        .iter()
                                        .filter_map(|item| item.get("error").and_then(Value::as_str))
                                        .collect::<Vec<_>>()
                                        .join("；")
                                })
                                .unwrap_or_default();
                            if added.is_empty() {
                                Err(if errors.is_empty() { "未能加入文件".to_owned() } else { errors })
                            } else {
                                Ok(format!("已加入知识库：{added}"))
                            }
                        }
                        Err(err) => Err(format!("无法解析知识库结果：{err}")),
                    }
                }
                Ok(output) => Err(tail_text(
                    &String::from_utf8_lossy(&output.stderr),
                    300,
                )),
                Err(err) => Err(format!("无法运行知识库命令：{err}")),
            };
            let _ = tx.send(TaskEvent::KnowledgeAdded(result));
            ctx.request_repaint();
        });
    }

    fn remove_knowledge(&mut self, id: &str) {
        let id = id.to_owned();
        let tx = self.task_tx.clone();
        let ctx = self.ctx.clone();
        thread::spawn(move || {
            let output = Command::new(ai_bin())
                .args(["knowledge", "remove", id.as_str()])
                .env("PYTHONUTF8", "1")
                .stdin(Stdio::null())
                .output();
            let result = match output {
                Ok(output) if output.status.success() => Ok("已从知识库移除。".to_owned()),
                Ok(output) => Err(tail_text(&String::from_utf8_lossy(&output.stderr), 300)),
                Err(err) => Err(format!("无法运行知识库命令：{err}")),
            };
            let _ = tx.send(TaskEvent::KnowledgeAdded(result));
            ctx.request_repaint();
        });
    }

    fn image_generation_window(&mut self, ctx: &egui::Context) {
        if !self.show_image_gen {
            return;
        }
        let mut open = self.show_image_gen;
        let mut generate = false;
        let p = self.theme.palette();
        let engine = self.image_engine.clone();
        let image_model = self.image_model.clone();
        let texture = self.image_texture.clone();
        let result = self.image_result.clone();
        let busy = self.image_busy;
        egui::Window::new("生成图片")
            .open(&mut open)
            .collapsible(false)
            .resizable(true)
            .default_width(560.0)
            .show(ctx, |ui| {
                ui.set_min_width(500.0);
                ui.label(
                    RichText::new(if engine.installed {
                        format!(
                            "本地图像引擎（stable-diffusion.cpp，{}）：图片只在本机生成。",
                            if engine.backend == "vulkan" { "Vulkan GPU" } else { "CPU（较慢）" }
                        )
                    } else {
                        "未安装图像引擎，无法生成图片。".to_owned()
                    })
                    .size(12.0)
                    .color(if engine.installed { p.muted } else { p.warning }),
                );
                ui.label(
                    RichText::new(if image_model.is_empty() {
                        "尚未选择绘图模型：请先在模型管理里下载一个“修图”模型并点“设为绘图模型”。"
                            .to_owned()
                    } else {
                        format!("绘图模型：{image_model}")
                    })
                    .size(12.0)
                    .color(if image_model.is_empty() { p.warning } else { p.muted }),
                );
                ui.add_space(4.0);
                ui.add(
                    egui::TextEdit::multiline(&mut self.image_prompt)
                        .hint_text("描述你想生成的图片，例如：夕阳下的长江边古城，水彩风格")
                        .desired_rows(3)
                        .desired_width(f32::INFINITY),
                );
                ui.horizontal_wrapped(|ui| {
                    ui.label(RichText::new("尺寸").size(12.0).color(p.muted));
                    for (w, h) in [(256u32, 256u32), (512, 512), (512, 768), (768, 512), (768, 768)] {
                        let selected = self.image_width == w && self.image_height == h;
                        let label = format!("{w}×{h}");
                        if ui.selectable_label(selected, label).clicked() {
                            self.image_width = w;
                            self.image_height = h;
                        }
                    }
                });
                ui.horizontal(|ui| {
                    ui.label(RichText::new("步数").size(12.0).color(p.muted));
                    ui.add(egui::Slider::new(&mut self.image_steps, 1..=30));
                    ui.label(
                        RichText::new("CPU 生成较慢，建议 4–8 步、256–512 像素")
                            .size(11.0)
                            .color(p.muted),
                    );
                });
                ui.add_space(4.0);
                ui.horizontal(|ui| {
                    let ready = engine.installed
                        && !image_model.is_empty()
                        && !busy
                        && !self.image_prompt.trim().is_empty();
                    if ui
                        .add_enabled(
                            ready,
                            egui::Button::new(RichText::new("生成").color(p.on_accent)).fill(p.accent),
                        )
                        .clicked()
                    {
                        generate = true;
                    }
                    if busy {
                        ui.spinner();
                        ui.label(RichText::new("正在生成图片，可能需要几十秒到几分钟…").size(12.0).color(p.muted));
                    }
                });
                if let Some(image) = &result {
                    ui.separator();
                    ui.label(
                        RichText::new(format!(
                            "{}×{} · {} 步 · {} · {:.0} 秒",
                            image.width, image.height, image.steps, image.backend, image.elapsed
                        ))
                        .size(11.5)
                        .color(p.muted),
                    );
                    if let Some(texture) = &texture {
                        let native = texture.size_vec2();
                        let max_width = 440.0f32;
                        let scale = (max_width / native.x.max(1.0)).min(1.0);
                        ui.add(egui::Image::new(egui::load::SizedTexture::new(
                            texture.id(),
                            native * scale,
                        )));
                    }
                    ui.add(
                        egui::Label::new(RichText::new(&image.path).size(11.0).color(p.muted)).wrap(),
                    );
                    if ui.button("打开图片").clicked() {
                        let _ = Command::new("xdg-open").arg(&image.path).spawn();
                    }
                }
            });
        self.show_image_gen = open;
        if generate {
            self.start_image_generation();
        }
    }

    fn knowledge_window(&mut self, ctx: &egui::Context) {
        if !self.show_knowledge {
            return;
        }
        if !self.knowledge_loaded && !self.knowledge_loading {
            self.refresh_knowledge();
        }
        let mut open = self.show_knowledge;
        let mut add: Option<String> = None;
        let mut remove: Option<String> = None;
        let p = self.theme.palette();
        egui::Window::new("知识库")
            .open(&mut open)
            .collapsible(false)
            .resizable(true)
            .default_width(560.0)
            .show(ctx, |ui| {
                ui.set_min_width(480.0);
                ui.label(
                    RichText::new("把常用资料加入本地知识库；每次提问会自动查找相关片段提供给模型参考。")
                        .size(12.5)
                        .color(p.text),
                );
                ui.label(
                    RichText::new("资料越多，回答越贴合你的工作；文件只在本机解析和保存，不会上传。")
                        .size(11.0)
                        .color(p.muted),
                );
                ui.add_space(4.0);
                ui.horizontal(|ui| {
                    ui.add(
                        egui::TextEdit::singleline(&mut self.knowledge_input)
                            .hint_text("输入文件路径（PDF / Word / Excel / 文本 / 图片）")
                            .desired_width(340.0),
                    );
                    if accent_button(ui, "加入知识库", &p).clicked()
                        && !self.knowledge_input.trim().is_empty()
                    {
                        add = Some(self.knowledge_input.trim().to_owned());
                    }
                });
                if let Some(error) = &self.knowledge_error {
                    ui.colored_label(p.danger, error);
                }
                ui.separator();
                ui.label(
                    RichText::new(format!("已收录 {} 份资料", self.knowledge_items.len()))
                        .size(12.0)
                        .strong()
                        .color(p.text),
                );
                egui::ScrollArea::vertical()
                    .id_salt("ezhou-knowledge-list")
                    .max_height(260.0)
                    .show(ui, |ui| {
                        for item in &self.knowledge_items {
                            egui::Frame::new()
                                .fill(p.bg)
                                .corner_radius(10)
                                .inner_margin(egui::Margin::symmetric(10, 6))
                                .show(ui, |ui| {
                                    ui.horizontal(|ui| {
                                        ui.vertical(|ui| {
                                            ui.label(
                                                RichText::new(&item.name)
                                                    .size(13.0)
                                                    .strong()
                                                    .color(p.text),
                                            );
                                            ui.label(
                                                RichText::new(format!(
                                                    "{} · {} 字符 · {} 段",
                                                    item.kind, item.chars, item.chunks
                                                ))
                                                .size(11.0)
                                                .color(p.muted),
                                            );
                                        });
                                        ui.with_layout(
                                            egui::Layout::right_to_left(egui::Align::Center),
                                            |ui| {
                                                if ui
                                                    .add(
                                                        egui::Button::new(
                                                            RichText::new("移除")
                                                                .size(11.5)
                                                                .color(p.muted),
                                                        )
                                                        .frame(false),
                                                    )
                                                    .clicked()
                                                {
                                                    remove = Some(item.id.clone());
                                                }
                                            },
                                        );
                                    });
                                });
                            ui.add_space(4.0);
                        }
                        if self.knowledge_items.is_empty() && self.knowledge_loaded {
                            ui.label(
                                RichText::new("还没有资料。可以加入 PDF、Word、Excel、文本或图片。")
                                    .size(11.5)
                                    .color(p.muted),
                            );
                        }
                    });
                ui.separator();
                ui.label(
                    RichText::new("提示：在对话里直接附加的文件只用于当前问题；加入知识库的资料会长期保存并自动参与后续提问。")
                        .size(11.0)
                        .color(p.muted),
                );
            });
        self.show_knowledge = open;
        if let Some(path) = add {
            self.knowledge_input.clear();
            self.add_knowledge_path(&path);
        }
        if let Some(id) = remove {
            self.remove_knowledge(&id);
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
                ui.set_min_width(600.0);
                ui.horizontal_wrapped(|ui| {
                    if !self.catalog.version.is_empty() {
                        let mode = if self.catalog.from_cache {
                            "离线缓存"
                        } else {
                            "已同步"
                        };
                        ui.label(
                            RichText::new(format!("模型目录 {} · {}", self.catalog.version, mode))
                                .size(11.5)
                                .color(p.muted),
                        );
                        if self.catalog.discovered > 0 {
                            ui.label(
                                RichText::new(format!(
                                    "· 自动发现 {} 个最新模型",
                                    self.catalog.discovered
                                ))
                                .size(11.5)
                                .color(p.success),
                            );
                        }
                        if self.catalog.updated {
                            draw_chip(ui, "发现新版本", p.success, p.accent_soft);
                        }
                    }
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        let refresh_label = if self.models_refreshing { "正在更新…" } else { "检查更新" };
                        if ui
                            .add_enabled(
                                !self.models_refreshing,
                                egui::Button::new(refresh_label),
                            )
                            .clicked()
                        {
                            action = Some(ModelAction::Refresh);
                        }
                        if self.image_engine.installed && ui.button("生成图片").clicked() {
                            self.show_image_gen = true;
                        }
                    });
                });
                ui.label(
                    RichText::new(if self.image_engine.installed {
                        format!(
                            "图像引擎：已安装（{}）· {}",
                            if self.image_engine.backend == "vulkan" { "Vulkan" } else { "CPU" },
                            self.image_engine.version
                        )
                    } else {
                        "图像引擎：未安装".to_owned()
                    })
                    .size(11.0)
                    .color(p.muted),
                );
                if !self.catalog.error.is_empty() {
                    ui.label(
                        RichText::new(&self.catalog.error)
                            .size(11.0)
                            .color(p.muted),
                    );
                }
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
                                "{} 线程 · 内存 {} MB · 显存 {} MB",
                                hardware.threads, hardware.memory_mb, hardware.vram_mb
                            ))
                            .size(11.0)
                            .color(p.muted),
                        );
                    });
                }
                if !self.models_loaded {
                    ui.horizontal(|ui| {
                        ui.spinner();
                        ui.label("正在获取最新模型列表…");
                    });
                }
                if self.models_refreshing {
                    ui.horizontal(|ui| {
                        ui.spinner();
                        ui.label("正在更新模型目录…");
                    });
                }
                // Category tabs: all five task families found online, plus All.
                let mut chosen_category: Option<String> = None;
                ui.horizontal_wrapped(|ui| {
                    for (key, label) in [
                        ("all", "全部"),
                        ("chat", "对话"),
                        ("reasoning", "推理"),
                        ("office", "办公"),
                        ("image", "修图"),
                        ("video", "视频"),
                    ] {
                        let count = if key == "all" {
                            self.models.len()
                        } else {
                            self.models.iter().filter(|m| m.category == key).count()
                        };
                        let picked = self.model_category_filter == key;
                        let button = egui::Button::new(
                            RichText::new(format!("{} {}", label, count))
                                .size(12.5)
                                .color(if picked { p.accent } else { p.text }),
                        )
                        .fill(if picked { p.accent_soft } else { p.card })
                        .stroke(egui::Stroke::new(
                            1.0,
                            if picked { p.accent } else { p.border },
                        ))
                        .corner_radius(14);
                        if ui.add(button).clicked() {
                            chosen_category = Some(key.to_owned());
                        }
                    }
                });
                if let Some(category) = chosen_category {
                    self.model_category_filter = category;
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
                                "本机内存约 {} GB：列表已按本机硬件标注适配程度，请优先选择“推荐”的模型。",
                                (memory_mb + 512) / 1024
                            ),
                        );
                    }
                }
                ui.add_space(4.0);
                // Hardware first: runnable models, then the best fit for this PC.
                let filter = self.model_category_filter.clone();
                let mut visible: Vec<&ModelInfo> = self
                    .models
                    .iter()
                    .filter(|model| filter == "all" || model.category == filter)
                    .collect();
                visible.sort_by(|a, b| {
                    (!a.runnable)
                        .cmp(&(!b.runnable))
                        .then_with(|| recommendation_rank(&a.rec_level).cmp(&recommendation_rank(&b.rec_level)))
                        .then_with(|| a.label.to_lowercase().cmp(&b.label.to_lowercase()))
                });
                if let Some(best) = visible.first() {
                    ui.label(
                        RichText::new(format!(
                            "按本机硬件适配度排序 · 本机首选：{}（{}）",
                            best.label, best.rec_label
                        ))
                        .size(11.5)
                        .color(p.muted),
                    );
                }
                egui::ScrollArea::vertical()
                    .id_salt("ezhou-model-list")
                    .max_height(430.0)
                    .auto_shrink([false, false])
                    .show(ui, |ui| {
                        if visible.is_empty() {
                            ui.label(
                                RichText::new("该分类暂未发现在线模型；可点击右上角“检查更新”。")
                                    .size(12.0)
                                    .color(p.muted),
                            );
                        }
                        for model in visible.iter().copied() {
                            render_model_card(
                                ui,
                                model,
                                &p,
                                &mut action,
                                self.downloading.contains(&model.name),
                            );
                        }
                    });
                ui.add_space(4.0);
                ui.label(
                    RichText::new("模型只保存在本机；下载可暂停、继续和断点续传。修图/视频模型当前只分类并评估硬件，需另装专用引擎后才能运行。")
                        .size(11.5)
                        .color(p.muted),
                );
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
        let mut messages_changed = false;
        let selected_model = self.selected_model.clone();
        let logo = self.logo.clone();
        let avatar = self.user_avatar.clone();
        egui::CentralPanel::default()
            .frame(
                egui::Frame::new()
                    .fill(p.panel)
                    .inner_margin(egui::Margin::symmetric(18, 6)),
            )
            .show(ui, |ui| {
                ui.style_mut().interaction.selectable_labels = true;
                // Composer lives INSIDE the chat column (same width/margins as
                // the messages), bottom-aligned like the prototype.
                self.composer(ui);
                if self.messages.is_empty() {
                    egui::ScrollArea::vertical()
                        .id_salt("ezhou-welcome-scroll")
                        .auto_shrink([false, false])
                        .show(ui, |ui| {
                            ui.vertical_centered(|ui| {
                                ui.add_space(30.0);
                                ui.add(egui::Image::new(logo_texture(&logo, 64.0)));
                                ui.add_space(6.0);
                                ui.label(
                                    RichText::new(APP_TITLE).size(22.0).strong().color(p.text),
                                );
                                ui.label(
                                    RichText::new("本地 AI · 办公与桌面助手")
                                        .size(12.5)
                                        .color(p.muted),
                                );
                                ui.add_space(16.0);
                                for task in WELCOME_TASKS {
                                    let button = egui::Button::new(
                                        RichText::new(task).size(13.5).color(p.text),
                                    )
                                    .fill(p.panel)
                                    .stroke(egui::Stroke::new(1.0, p.border))
                                    .corner_radius(14)
                                    .min_size(egui::vec2(400.0, 32.0));
                                    if ui
                                        .add_enabled(self.bridge_ready && !self.busy, button)
                                        .clicked()
                                    {
                                        chosen = Some(task.to_owned());
                                    }
                                }
                                if selected_model.is_empty() && self.models_loaded {
                                    ui.add_space(10.0);
                                    if accent_button(ui, "选择模型", &p).clicked() {
                                        open_models = true;
                                    }
                                }
                                ui.add_space(12.0);
                            });
                        });
                    return;
                }
                egui::ScrollArea::vertical()
                    .id_salt("ezhou-chat-scroll")
                    .auto_shrink([false, false])
                    .stick_to_bottom(true)
                    .show(ui, |ui| {
                        ui.add_space(8.0);
                        for message in &mut self.messages {
                            if render_message(ui, &logo, &avatar, message, &p) {
                                messages_changed = true;
                            }
                            ui.add_space(14.0);
                        }
                        // Thinking animation belongs to the answer area, not
                        // above the input box.  It shows only while the user's
                        // message (or a tool call) is waiting for the first
                        // streamed character and disappears as soon as text
                        // arrives.
                        let waiting_for_first_token = self.busy
                            && match self.messages.last() {
                                Some(UiMessage::User(_)) | Some(UiMessage::Tool { .. }) => true,
                                Some(UiMessage::AssistantPartial(text)) => text.trim().is_empty(),
                                _ => false,
                            };
                        if waiting_for_first_token {
                            thinking_indicator(ui, &logo, &p);
                            ui.add_space(14.0);
                        }
                    });
            });
        if messages_changed {
            self.persist_conversations();
        }
        if let Some(task) = chosen {
            self.input = task;
            self.focus_composer = true;
        }
        if open_models {
            self.show_models = true;
        }
    }

    /// Status line opacity: persistent while a turn/confirmation is active,
    /// otherwise it fades out ~4 s after changing (a transient toast).
    fn status_alpha(&self) -> Option<f32> {
        if self.busy || self.pending_confirm.is_some() {
            return Some(1.0);
        }
        let elapsed = self.status_changed_at.elapsed().as_secs_f32();
        if elapsed < 3.6 {
            Some(1.0)
        } else if elapsed < 4.6 {
            Some((1.0 - (elapsed - 3.6)).clamp(0.0, 1.0))
        } else {
            None
        }
    }

    fn composer(&mut self, ui: &mut egui::Ui) {
        let p = self.theme.palette();
        let mut send = false;
        let mut composer_response = None;
        let mut attach_clicked = false;
        let mut remove_path: Option<String> = None;
        let mut clear_clicked = false;
        let mut image_gen_clicked = false;
        egui::Panel::bottom("ezhou-ai-composer")
            .show_separator_line(false)
            .frame(
                egui::Frame::new()
                    .fill(p.panel)
                    .inner_margin(egui::Margin::symmetric(4, 8)),
            )
            .show(ui, |ui| {
                // Enter sends the message; Shift+Enter inserts a newline.
                // Consume plain Enter before the multiline TextEdit sees it
                // so it does not also insert a newline.  Ctrl+Enter remains
                // supported below.
                let composer_focused =
                    ui.memory(|memory| memory.has_focus(egui::Id::unique(COMPOSER_INPUT_ID)));
                let enter_send = composer_focused
                    && ui.input_mut(|input| {
                        input.consume_key(egui::Modifiers::NONE, egui::Key::Enter)
                    });
                if enter_send {
                    send = true;
                }
                egui::Frame::new()
                    .fill(p.panel)
                    .stroke(egui::Stroke::new(1.0, p.border))
                    .corner_radius(18)
                    .inner_margin(egui::Margin::symmetric(16, 12))
                    .shadow(egui::epaint::Shadow {
                        offset: [0, 3],
                        blur: 14,
                        spread: 0,
                        color: Color32::from_black_alpha(16),
                    })
                    .show(ui, |ui| {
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
                                            format!(
                                                "{} · 解析失败：{}",
                                                item.name,
                                                truncate_text(error, 60)
                                            ),
                                            p.danger,
                                        ),
                                        AttachmentStatus::Ready => {
                                            let info = item.info.as_ref();
                                            let kind = info.map(|i| i.kind.clone()).unwrap_or_default();
                                            let chars = info.map(|i| i.chars).unwrap_or(0);
                                            let mut label =
                                                format!("{} · {} · {} 字符", item.name, kind, chars);
                                            if let Some(info) = info {
                                                if let (Some(w), Some(h)) = (info.width, info.height) {
                                                    label = format!(
                                                        "{} · {} {}x{} · {} 字符",
                                                        item.name, kind, w, h, chars
                                                    );
                                                }
                                            }
                                            (label, p.text)
                                        }
                                    };
                                    egui::Frame::new()
                                        .fill(p.bg)
                                        .stroke(egui::Stroke::new(1.0, p.border))
                                        .corner_radius(14)
                                        .inner_margin(egui::Margin::symmetric(10, 4))
                                        .show(ui, |ui| {
                                            ui.horizontal(|ui| {
                                                let response = ui
                                                    .label(RichText::new(text).size(11.5).color(color));
                                                if !hover.is_empty() {
                                                    response.on_hover_text(hover.clone());
                                                }
                                                if ui
                                                    .add(
                                                        egui::Button::new(
                                                            RichText::new("×")
                                                                .size(12.0)
                                                                .color(p.muted),
                                                        )
                                                        .frame(false),
                                                    )
                                                    .on_hover_text("移除附件")
                                                    .clicked()
                                                {
                                                    remove_path = Some(item.path.clone());
                                                }
                                            });
                                        });
                                }
                            });
                            ui.add_space(2.0);
                        }
                        // The circular send arrow sits immediately after the
                        // input box (Doubao-style), not in the toolbar below.
                        ui.horizontal(|ui| {
                            let edit = composer_text_edit(&mut self.input, (ui.available_width() - 48.0).max(240.0));
                            composer_response = Some(ui.add(edit));
                            ui.add_space(4.0);
                            let send_enabled = !self.busy
                                && self.bridge_ready
                                && !self.input.trim().is_empty();
                            let send_button = egui::Button::new(
                                RichText::new("↑")
                                    .size(18.0)
                                    .strong()
                                    .color(p.on_accent),
                            )
                            .fill(if send_enabled { p.accent } else { p.muted })
                            .corner_radius(17)
                            .min_size(egui::vec2(34.0, 34.0));
                            if ui.add_enabled(send_enabled, send_button).clicked() {
                                send = true;
                            }
                        });
                        ui.add_space(2.0);
                        ui.horizontal(|ui| {
                            if ui
                                .add(
                                    egui::Button::new(
                                        RichText::new("＋ 附件").size(13.0).color(p.muted),
                                    )
                                    .frame(false),
                                )
                                .on_hover_text("添加图片、PDF、Word、Excel 等附件")
                                .clicked()
                            {
                                attach_clicked = true;
                            }
                            if ui
                                .add(
                                    egui::Button::new(
                                        RichText::new("生成图片").size(13.0).color(p.muted),
                                    )
                                    .frame(false),
                                )
                                .on_hover_text("用本地图像引擎按文字描述生成图片")
                                .clicked()
                            {
                                image_gen_clicked = true;
                            }
                            if ui
                                .add(
                                    egui::Button::new(RichText::new("×").size(16.0).color(p.muted))
                                        .frame(false),
                                )
                                .on_hover_text("清空输入和附件")
                                .clicked()
                            {
                                clear_clicked = true;
                            }
                            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                draw_chip(ui, "上下文 4K", p.muted, p.bg);
                                draw_chip(ui, "本地模型", p.text, p.bg);
                            });
                        });
                    });
                ui.add_space(2.0);
            });
        if attach_clicked {
            self.show_attach = true;
        }
        if image_gen_clicked {
            self.show_image_gen = true;
        }
        if clear_clicked {
            self.input.clear();
            self.attachments.clear();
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
    fn sync_current_conversation(&mut self) {
        let now = now_epoch();
        if let Some(conversation) = self
            .conversations
            .iter_mut()
            .find(|item| item.id == self.current_conversation)
        {
            conversation.messages = self.messages.clone();
            conversation.updated_at = now;
        } else {
            self.conversations.insert(
                0,
                Conversation {
                    id: self.current_conversation.clone(),
                    title: "新对话".to_owned(),
                    created_at: now,
                    updated_at: now,
                    messages: self.messages.clone(),
                },
            );
        }
    }

    fn persist_conversations(&mut self) {
        self.sync_current_conversation();
        save_conversations(&self.conversations);
    }

    fn context_messages(&self) -> Vec<Value> {
        let mut out = Vec::new();
        for message in &self.messages {
            match message {
                UiMessage::User(text) => out.push(json!({"role": "user", "content": text})),
                UiMessage::Assistant(text) => {
                    out.push(json!({"role": "assistant", "content": text}))
                }
                UiMessage::AssistantPartial(text) => {
                    if !text.is_empty() {
                        out.push(json!({"role": "assistant", "content": text}));
                    }
                }
                _ => {}
            }
        }
        out
    }

    fn send_history_to_bridge(&mut self) {
        let messages = self.context_messages();
        self.send_bridge(json!({"type": "load", "messages": messages}));
    }

    fn start_new_conversation(&mut self) {
        if self.busy {
            self.messages
                .push(notice("请等待当前回复完成再新建对话。".to_owned()));
            return;
        }
        self.persist_conversations();
        let conversation = new_empty_conversation();
        self.current_conversation = conversation.id.clone();
        self.conversations.insert(0, conversation);
        self.messages.clear();
        self.input.clear();
        self.pending_confirm = None;
        self.send_bridge(json!({"type": "reset"}));
        self.status = "新对话".to_owned();
        self.focus_composer = true;
        self.persist_conversations();
    }

    fn switch_conversation(&mut self, id: &str) {
        if id == self.current_conversation {
            return;
        }
        if self.busy {
            self.messages
                .push(notice("请等待当前回复完成再切换对话。".to_owned()));
            return;
        }
        self.persist_conversations();
        let Some(conversation) = self
            .conversations
            .iter()
            .find(|item| item.id == id)
            .cloned()
        else {
            return;
        };
        self.current_conversation = id.to_owned();
        self.messages = conversation.messages;
        self.pending_confirm = None;
        self.send_history_to_bridge();
        self.status = "已切换到历史对话".to_owned();
        self.focus_composer = true;
        self.show_history = false;
    }

    fn delete_conversation(&mut self, id: &str) {
        if self.busy {
            return;
        }
        let was_current = id == self.current_conversation;
        self.conversations.retain(|item| item.id != id);
        if was_current {
            if self.conversations.is_empty() {
                let conversation = new_empty_conversation();
                self.current_conversation = conversation.id.clone();
                self.conversations.push(conversation);
                self.messages.clear();
                self.send_bridge(json!({"type": "reset"}));
            } else {
                self.conversations
                    .sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
                let next = self.conversations[0].clone();
                self.current_conversation = next.id.clone();
                self.messages = next.messages;
                self.send_history_to_bridge();
            }
        }
        self.persist_conversations();
    }

    fn history_window(&mut self, ctx: &egui::Context) {
        if !self.show_history {
            return;
        }
        let mut open = self.show_history;
        let mut switch: Option<String> = None;
        let mut delete: Option<String> = None;
        let mut new_chat = false;
        let p = self.theme.palette();
        egui::Window::new("对话历史")
            .open(&mut open)
            .collapsible(false)
            .resizable(true)
            .default_width(470.0)
            .default_height(480.0)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    if accent_button(ui, "新建对话", &p).clicked() {
                        new_chat = true;
                    }
                    ui.label(
                        RichText::new("对话自动保存在本机")
                            .size(11.0)
                            .color(p.muted),
                    );
                });
                ui.separator();
                egui::ScrollArea::vertical()
                    .id_salt("ezhou-history-list")
                    .max_height(400.0)
                    .show(ui, |ui| {
                        for conversation in &self.conversations {
                            let is_current = conversation.id == self.current_conversation;
                            egui::Frame::new()
                                .fill(if is_current { p.accent_soft } else { p.card })
                                .stroke(egui::Stroke::new(1.0, p.border))
                                .corner_radius(10)
                                .inner_margin(egui::Margin::symmetric(10, 6))
                                .show(ui, |ui| {
                                    ui.set_width(ui.available_width());
                                    ui.horizontal(|ui| {
                                        ui.vertical(|ui| {
                                            ui.label(
                                                RichText::new(&conversation.title)
                                                    .size(13.5)
                                                    .strong()
                                                    .color(p.text),
                                            );
                                            ui.label(
                                                RichText::new(format!(
                                                    "{} 条消息 · {}",
                                                    conversation.messages.len(),
                                                    format_ago(conversation.updated_at)
                                                ))
                                                .size(11.0)
                                                .color(p.muted),
                                            );
                                        });
                                        ui.with_layout(
                                            egui::Layout::right_to_left(egui::Align::Center),
                                            |ui| {
                                                if ui.small_button("删除").clicked() {
                                                    delete = Some(conversation.id.clone());
                                                }
                                                if !is_current && ui.small_button("打开").clicked()
                                                {
                                                    switch = Some(conversation.id.clone());
                                                }
                                            },
                                        );
                                    });
                                });
                            ui.add_space(4.0);
                        }
                    });
            });
        self.show_history = open;
        if new_chat {
            self.start_new_conversation();
            self.show_history = false;
        }
        if let Some(id) = switch {
            self.switch_conversation(&id);
        }
        if let Some(id) = delete {
            self.delete_conversation(&id);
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
                    .push(notice("请输入要附加的文件路径。".to_owned()));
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

        if self.status != self.last_status_seen {
            self.last_status_seen = self.status.clone();
            self.status_changed_at = Instant::now();
        }
        // Chat notices (e.g. “已加入知识库…”) are toasts: they fade out and
        // are dropped after a few seconds instead of staying in the transcript.
        let now = Instant::now();
        self.messages.retain(|message| match message {
            UiMessage::Notice(_, Some(at)) => now.duration_since(*at).as_secs_f32() < 5.5,
            _ => true,
        });
        if self.status_alpha().map(|alpha| alpha > 0.0 || alpha < 1.0).unwrap_or(false)
            || self
                .messages
                .iter()
                .any(|message| matches!(message, UiMessage::Notice(_, Some(_))))
        {
            ctx.request_repaint_after(Duration::from_millis(120));
        }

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
        // Left history sidebar + top bar + bottom composer frame the chat.
        self.sidebar(ui);
        self.top_bar(ui);
        self.chat_panel(ui);
        self.model_window(ui.ctx());
        self.settings_window(ui.ctx());
        self.attachment_window(ui.ctx());
        self.knowledge_window(ui.ctx());
        self.image_generation_window(ui.ctx());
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

/// The Ezhou seal artwork is portrait (native 286x512 PNG), not square.
/// Return a size that preserves its aspect ratio for a requested height.
fn logo_size_for_height(native: [usize; 2], height: f32) -> egui::Vec2 {
    let aspect = if native[1] > 0 {
        native[0] as f32 / native[1] as f32
    } else {
        1.0
    };
    egui::vec2(height * aspect, height)
}

/// Aspect-correct texture sizing: never stretch the seal to a square box.
fn logo_texture(logo: &egui::TextureHandle, height: f32) -> egui::load::SizedTexture {
    let size = logo_size_for_height(logo.resolution(), height);
    egui::load::SizedTexture::new(logo.id(), size)
}

/// Small rounded "user" avatar for the right-hand side of user prompts.
fn user_avatar(ui: &mut egui::Ui, p: &Palette) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(24.0, 24.0), egui::Sense::hover());
    ui.painter()
        .circle_filled(rect.center(), 12.0, p.accent_soft);
    ui.painter().text(
        rect.center(),
        egui::Align2::CENTER_CENTER,
        "我",
        egui::FontId::proportional(12.0),
        p.accent,
    );
}

/// Borderless copy text button used in message headers.
fn copy_button(ui: &mut egui::Ui, text: &str, p: &Palette) {
    // Per-message "已复制" confirmation, kept in egui's temporary data so no
    // persistent state or enum change is needed.  It disappears after ~1.8 s.
    let id = egui::Id::new("ezhou-copy-feedback").with(text);
    let now = ui.input(|input| input.time);
    let copied_until: f64 = ui
        .memory(|memory| memory.data.get_temp::<f64>(id))
        .unwrap_or(0.0);
    let showing_confirmation = copied_until > now;
    if showing_confirmation {
        // Keep repainting so the confirmation reverts to "复制" on time even
        // when the message list is otherwise idle.
        ui.ctx().request_repaint_after(Duration::from_millis(100));
    }
    let label = if showing_confirmation { "已复制" } else { "复制" };
    let color = if showing_confirmation { p.success } else { p.muted };
    let hover = if showing_confirmation {
        "已复制到剪贴板"
    } else {
        "复制到剪贴板"
    };
    let button = egui::Button::new(RichText::new(label).size(11.0).color(color)).frame(false);
    if ui.add(button).on_hover_text(hover).clicked() {
        ui.ctx().copy_text(text.to_owned());
        ui.memory_mut(|memory| {
            memory.data.insert_temp(id, now + 1.8);
        });
        ui.ctx().request_repaint_after(Duration::from_millis(100));
    }
}

/// Natural width of a message bubble's text at the given wrap limit.  The
/// message bubbles must hug short text ("你好") instead of being stretched to
/// a fixed width or to the whole chat column; long text still wraps at the
/// limit.  Measured with the same body font the TextEdit below uses.
fn bubble_text_width(ui: &egui::Ui, text: &str, max_width: f32, color: Color32) -> f32 {
    let font_id = egui::TextStyle::Body.resolve(ui.style());
    let galley = ui.ctx().fonts_mut(|fonts| {
        fonts.layout(text.to_owned(), font_id, color, max_width)
    });
    galley.size().x.clamp(16.0, max_width)
}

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
                draw_chip(ui, &model.category_label, p.accent, p.accent_soft);
                if model.discovered {
                    draw_chip(ui, "最新发现", p.accent, p.accent_soft);
                }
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
                        _ if !model.runnable => {
                            let hint = if model.category == "image" {
                                "图像引擎（stable-diffusion.cpp）未安装，暂不能生成图片；视频生成尚未支持。请更新到较新的 ISO。"
                            } else if model.category == "video" {
                                "视频生成尚未支持（当前引擎 stable-diffusion.cpp 仅接入了图片生成）；该模型已分类并评估硬件，暂不提供下载"
                            } else {
                                "当前引擎仅支持对话/推理/办公模型；该模型已分类并评估硬件，需另装专用引擎后才能运行"
                            };
                            ui.label(RichText::new(hint).size(11.5).color(p.warning));
                        }
                        _ if model.category == "image" => {
                            if model.installed {
                                if model.image_selected {
                                    ui.label(
                                        RichText::new("当前绘图模型")
                                            .size(12.0)
                                            .color(p.success),
                                    );
                                } else if accent_button(ui, "设为绘图模型", p).clicked() {
                                    *action = Some(ModelAction::UseImage(model.name.clone()));
                                }
                            } else if starting {
                                ui.spinner();
                                ui.label(RichText::new("正在启动下载…").size(11.5).color(p.muted));
                            } else if ui.button("下载").clicked() {
                                *action = Some(ModelAction::Download(model.name.clone()));
                            }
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

fn data_home() -> PathBuf {
    if let Some(value) = std::env::var_os("XDG_DATA_HOME") {
        if !value.is_empty() {
            return PathBuf::from(value);
        }
    }
    PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".local/share")
}

fn conversations_path() -> PathBuf {
    data_home().join("ezhou-ai").join("conversations.json")
}

fn now_epoch() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_secs() as i64)
        .unwrap_or(0)
}

fn new_empty_conversation() -> Conversation {
    let now = now_epoch();
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_nanos())
        .unwrap_or(0);
    Conversation {
        id: format!("c-{nanos}"),
        title: "新对话".to_owned(),
        created_at: now,
        updated_at: now,
        messages: Vec::new(),
    }
}

fn message_to_json(message: &UiMessage) -> Value {
    match message {
        UiMessage::User(text) => json!({"kind": "user", "text": text}),
        UiMessage::Assistant(text) => json!({"kind": "assistant", "text": text}),
        UiMessage::AssistantPartial(text) => json!({"kind": "assistant", "text": text}),
        UiMessage::Tool {
            name,
            arguments,
            result,
            ..
        } => json!({
            "kind": "tool",
            "name": name,
            "arguments": arguments,
            "result": result,
        }),
        UiMessage::Notice(text, _) => json!({"kind": "notice", "text": text}),
        UiMessage::Error(text) => json!({"kind": "error", "text": text}),
    }
}

fn message_from_json(value: &Value) -> Option<UiMessage> {
    let kind = value.get("kind")?.as_str()?;
    let text = value
        .get("text")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned();
    match kind {
        "user" => Some(UiMessage::User(text)),
        "assistant" => Some(UiMessage::Assistant(text)),
        "tool" => Some(UiMessage::Tool {
            id: String::new(),
            name: value
                .get("name")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned(),
            arguments: value
                .get("arguments")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned(),
            result: value
                .get("result")
                .and_then(Value::as_str)
                .map(str::to_owned),
        }),
        "notice" => Some(UiMessage::Notice(text, Some(Instant::now()))),
        "error" => Some(UiMessage::Error(text)),
        _ => None,
    }
}

fn load_conversations() -> Vec<Conversation> {
    let text = match fs::read_to_string(conversations_path()) {
        Ok(text) => text,
        Err(_) => return Vec::new(),
    };
    let value: Value = match serde_json::from_str(&text) {
        Ok(value) => value,
        Err(_) => return Vec::new(),
    };
    let mut result = Vec::new();
    if let Some(items) = value.get("conversations").and_then(Value::as_array) {
        for item in items {
            let Some(id) = item.get("id").and_then(Value::as_str) else {
                continue;
            };
            if id.is_empty() {
                continue;
            }
            let messages = item
                .get("messages")
                .and_then(Value::as_array)
                .map(|items| items.iter().filter_map(message_from_json).collect())
                .unwrap_or_default();
            result.push(Conversation {
                id: id.to_owned(),
                title: item
                    .get("title")
                    .and_then(Value::as_str)
                    .unwrap_or("新对话")
                    .to_owned(),
                created_at: item.get("created_at").and_then(Value::as_i64).unwrap_or(0),
                updated_at: item.get("updated_at").and_then(Value::as_i64).unwrap_or(0),
                messages,
            });
        }
    }
    result
}

fn save_conversations(conversations: &[Conversation]) {
    let items: Vec<Value> = conversations
        .iter()
        .map(|conversation| {
            json!({
                "id": conversation.id,
                "title": conversation.title,
                "created_at": conversation.created_at,
                "updated_at": conversation.updated_at,
                "messages": conversation.messages.iter().map(message_to_json).collect::<Vec<_>>(),
            })
        })
        .collect();
    let payload = json!({"version": 1, "conversations": items});
    let path = conversations_path();
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    if let Ok(text) = serde_json::to_string_pretty(&payload) {
        let temporary = path.with_extension("tmp");
        if fs::write(&temporary, text).is_ok() {
            let _ = fs::rename(&temporary, &path);
        }
    }
}

/// A short-lived chat notice: shown for a few seconds, then removed.
fn notice(text: String) -> UiMessage {
    UiMessage::Notice(text, Some(Instant::now()))
}

fn title_from_prompt(text: &str) -> String {
    let title: String = text
        .lines()
        .next()
        .unwrap_or("")
        .trim()
        .chars()
        .take(24)
        .collect();
    if title.is_empty() {
        "新对话".to_owned()
    } else {
        title
    }
}

fn format_ago(epoch: i64) -> String {
    let delta = now_epoch() - epoch;
    if delta < 60 {
        "刚刚".to_owned()
    } else if delta < 3600 {
        format!("{} 分钟前", delta / 60)
    } else if delta < 86400 {
        format!("{} 小时前", delta / 3600)
    } else {
        format!("{} 天前", delta / 86400)
    }
}

fn parse_knowledge(value: &Value) -> Option<KnowledgeItem> {
    Some(KnowledgeItem {
        id: value.get("id")?.as_str()?.to_owned(),
        name: value
            .get("name")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        kind: value
            .get("kind")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        chars: value.get("chars").and_then(Value::as_u64).unwrap_or(0) as usize,
        chunks: value.get("chunks").and_then(Value::as_u64).unwrap_or(0) as usize,
    })
}

fn parse_image_engine(value: &Value) -> ImageEngineInfo {
    ImageEngineInfo {
        installed: value
            .get("installed")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        backend: value
            .get("backend")
            .and_then(Value::as_str)
            .unwrap_or("none")
            .to_owned(),
        reason: value
            .get("reason")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        version: value
            .get("version")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
    }
}

fn parse_catalog(value: &Value) -> CatalogInfo {
    CatalogInfo {
        version: value
            .get("version")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        source: value
            .get("source")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        from_cache: value
            .get("from_cache")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        error: value
            .get("error")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned(),
        updated: value
            .get("updated")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        available: value
            .get("available")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        discovered: value
            .get("discovered")
            .and_then(Value::as_u64)
            .unwrap_or(0),
    }
}

fn render_message(
    ui: &mut egui::Ui,
    logo: &egui::TextureHandle,
    avatar: &egui::TextureHandle,
    message: &mut UiMessage,
    p: &Palette,
) -> bool {
    let mut changed = false;
    match message {
        UiMessage::User(text) => {
            ui.with_layout(egui::Layout::right_to_left(egui::Align::TOP), |ui| {
                ui.add(egui::Image::new(egui::load::SizedTexture::new(
                    avatar.id(),
                    egui::vec2(30.0, 30.0),
                )));
                ui.add_space(4.0);
                egui::Frame::new()
                    .fill(p.user_bubble)
                    .corner_radius(14)
                    .inner_margin(egui::Margin::symmetric(14, 9))
                    .show(ui, |ui| {
                        let max_text = 520.0;
                        let user_text_width =
                            bubble_text_width(ui, text, max_text, p.text);
                        ui.set_max_width(user_text_width + 28.0);
                        let response = ui.add(
                            egui::TextEdit::multiline(text)
                                .frame(egui::Frame::new())
                                .text_color(p.text)
                                .font(egui::TextStyle::Body)
                                .desired_rows(1)
                                .desired_width(user_text_width),
                        );
                        if response.changed() {
                            changed = true;
                        }
                    });
            });
        }
        UiMessage::Assistant(text) => {
            // Doubao-style reply: avatar + borderless text directly on the
            // chat background.  The copy action lives below the answer, still
            // outside any card border, and confirms success with "已复制".
            ui.with_layout(egui::Layout::left_to_right(egui::Align::TOP), |ui| {
                ui.add(egui::Image::new(logo_texture(logo, 30.0)));
                ui.add_space(6.0);
                ui.vertical(|ui| {
                    let max_text = (ui.available_width() - 12.0).clamp(180.0, 720.0);
                    let text_width =
                        bubble_text_width(ui, text, max_text, p.text);
                    // A few pixels of slack: the TextEdit/Label layout uses
                    // slightly less than the measured width, which otherwise
                    // wraps a one-line answer at the last character.
                    let content_width = (text_width + 16.0).max(72.0);
                    ui.set_max_width(content_width);
                    let response = ui.add(
                        egui::TextEdit::multiline(text)
                            .frame(egui::Frame::new())
                            .text_color(p.text)
                            .font(egui::TextStyle::Body)
                            .desired_rows(1)
                            .desired_width(text_width),
                    );
                    if response.changed() {
                        changed = true;
                    }
                    ui.add_space(2.0);
                    // Action row directly below the answer, left aligned with
                    // its text.  The label changes to "已复制" after a copy.
                    ui.allocate_ui_with_layout(
                        egui::vec2(content_width, 18.0),
                        egui::Layout::left_to_right(egui::Align::Center),
                        |ui| {
                            copy_button(ui, text.as_str(), p);
                        },
                    );
                });
            });
        }
        UiMessage::AssistantPartial(text) => {
            if text.trim().is_empty() {
                return false;
            }
            ui.with_layout(egui::Layout::left_to_right(egui::Align::TOP), |ui| {
                ui.add(egui::Image::new(logo_texture(logo, 30.0)));
                ui.add_space(6.0);
                ui.vertical(|ui| {
                    let max_text = (ui.available_width() - 12.0).clamp(180.0, 720.0);
                    let preview = truncate_text(text, 8000);
                    let text_width = bubble_text_width(ui, &preview, max_text, p.text);
                    let content_width = (text_width + 16.0).max(72.0);
                    ui.set_max_width(content_width);
                    // No spinner or status text once text exists: the answer
                    // itself replaces the thinking animation.
                    ui.add(
                        egui::Label::new(
                            RichText::new(preview).size(15.0).color(p.text),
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
            // Same content-sized layout as the assistant bubbles; the tool
            // card must not take the whole remaining chat height either.
            ui.with_layout(egui::Layout::left_to_right(egui::Align::TOP), |ui| {
                ui.add(egui::Image::new(logo_texture(logo, 30.0)));
                ui.add_space(6.0);
                egui::Frame::new()
                    .fill(p.panel)
                    .stroke(egui::Stroke::new(1.0, p.border))
                    .corner_radius(12)
                    .inner_margin(egui::Margin::symmetric(14, 10))
                    .show(ui, |ui| {
                        ui.vertical(|ui| {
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
                    });
            });
        }
        UiMessage::Notice(text, _) => {
            ui.label(RichText::new(text.as_str()).size(12.0).color(p.muted));
        }
        UiMessage::Error(text) => {
            ui.colored_label(p.danger, text.as_str());
        }
    }
    changed
}

/// Animated three-dot "thinking" indicator rendered in the answer area while
/// the model has not emitted its first character yet.  It vanishes by itself
/// once an AssistantPartial with text replaces the waiting state.
fn thinking_indicator(ui: &mut egui::Ui, logo: &egui::TextureHandle, p: &Palette) {
    ui.with_layout(egui::Layout::left_to_right(egui::Align::TOP), |ui| {
        ui.add(egui::Image::new(logo_texture(logo, 30.0)));
        ui.add_space(6.0);
        let phase = ((ui.input(|input| input.time) * 2.5) as i64) % 3;
        ui.horizontal(|ui| {
            ui.add_space(2.0);
            for index in 0..3 {
                let (rect, _) =
                    ui.allocate_exact_size(egui::vec2(9.0, 30.0), egui::Sense::hover());
                let alpha = if index == phase { 255 } else { 70 };
                let color = Color32::from_rgba_unmultiplied(
                    p.muted.r(),
                    p.muted.g(),
                    p.muted.b(),
                    alpha,
                );
                ui.painter().circle_filled(rect.center(), 3.5, color);
            }
        });
    });
    ui.ctx().request_repaint_after(Duration::from_millis(120));
}

fn model_category_label(category: &str) -> &'static str {
    match category {
        "reasoning" => "推理",
        "office" => "办公",
        "image" => "图像生成",
        "video" => "视频",
        _ => "对话",
    }
}

fn recommendation_rank(level: &str) -> u8 {
    match level {
        "recommended" => 0,
        "usable" => 1,
        "unknown" => 2,
        "not_recommended" => 3,
        "insufficient_disk" => 4,
        _ => 2,
    }
}

fn parse_model(value: &Value) -> Option<ModelInfo> {
    let rec = value.get("recommendation").cloned().unwrap_or_else(|| json!({}));
    let category = value
        .get("category")
        .and_then(Value::as_str)
        .unwrap_or("chat")
        .to_owned();
    let category_label = value
        .get("category_label")
        .and_then(Value::as_str)
        .filter(|text| !text.is_empty())
        .map(str::to_owned)
        .unwrap_or_else(|| model_category_label(&category).to_owned());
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
        image_selected: value
            .get("image_selected")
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
        category,
        category_label,
        runnable: value
            .get("runnable")
            .and_then(Value::as_bool)
            .unwrap_or(true),
        discovered: value
            .get("discovered")
            .and_then(Value::as_bool)
            .unwrap_or(false),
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

    #[test]
    fn logo_keeps_native_aspect_ratio() {
        let size = super::logo_size_for_height([286, 512], 72.0);
        assert!((size.y - 72.0).abs() < 0.001);
        assert!((size.x - 72.0 * 286.0 / 512.0).abs() < 0.01);
        assert!(size.x < size.y, "the seal is portrait, not square");
        let square = super::logo_size_for_height([100, 100], 24.0);
        assert_eq!((square.x, square.y), (24.0, 24.0));
    }

    #[test]
    fn conversation_roundtrip_keeps_messages_and_context_roles() {
        let message = super::UiMessage::Tool {
            id: "call-1".to_owned(),
            name: "run_shell".to_owned(),
            arguments: "{\"command\":\"ls\"}".to_owned(),
            result: Some("ok".to_owned()),
        };
        let restored = super::message_from_json(&super::message_to_json(&message))
            .expect("tool message round-trips");
        match restored {
            super::UiMessage::Tool { name, result, .. } => {
                assert_eq!(name, "run_shell");
                assert_eq!(result.as_deref(), Some("ok"));
            }
            _ => panic!("expected a tool message"),
        }
        let text = super::title_from_prompt("  第一行标题\n第二行更多内容");
        assert!(text.starts_with("第一行标题"));
        assert!(!text.contains('\n'));
        assert_eq!(super::title_from_prompt("   "), "新对话");
    }
}
