use eframe::egui::{self, Color32, RichText};
use serde_json::{json, Value};
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver, Sender, TryRecvError};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

const APP_TITLE: &str = "鄂州品牌网 AI 助手";
const AI_BIN: &str = "/usr/local/bin/ezhou-ai";
const CJK_FONT: &str = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc";

fn ai_bin() -> String {
    std::env::var("EZHOU_AI_BIN").unwrap_or_else(|_| AI_BIN.to_owned())
}

fn main() -> eframe::Result<()> {
    if std::env::args().any(|arg| arg == "--version") {
        println!("ezhou-ai-desktop {}", env!("CARGO_PKG_VERSION"));
        return Ok(());
    }
    if std::env::args().any(|arg| arg == "--self-test") {
        let (rgba, width, height) = load_logo_rgba();
        let font_ok = std::path::Path::new(CJK_FONT).is_file();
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
        return Ok(());
    }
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
    match fs::read(CJK_FONT) {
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
            eprintln!("无法加载中文字体 {CJK_FONT}: {err}");
        }
    }
}

#[derive(Clone)]
struct ModelInfo {
    name: String,
    label: String,
    size: u64,
    installed: bool,
    selected: bool,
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
}

enum TaskEvent {
    ModelsLoaded(Result<(String, Vec<ModelInfo>), String>),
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
    busy: bool,
    status: String,
    pending_confirm: Option<ConfirmRequest>,
    models: Vec<ModelInfo>,
    selected_model: String,
    models_loaded: bool,
    models_error: Option<String>,
    show_models: bool,
    downloading: Option<String>,
    task_tx: Sender<TaskEvent>,
    task_rx: Receiver<TaskEvent>,
}

impl EzhouAiApp {
    fn new(cc: &eframe::CreationContext<'_>) -> Self {
        setup_fonts(&cc.egui_ctx);
        let (rgba, width, height) = load_logo_rgba();
        let color_image =
            egui::ColorImage::from_rgba_unmultiplied([width as usize, height as usize], &rgba);
        let logo = cc.egui_ctx.load_texture(
            "ezhou-logo",
            color_image,
            egui::TextureOptions::LINEAR,
        );
        let (task_tx, task_rx) = mpsc::channel();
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
            busy: false,
            status: "正在连接本地助手…".to_owned(),
            pending_confirm: None,
            models: Vec::new(),
            selected_model: String::new(),
            models_loaded: false,
            models_error: None,
            show_models: false,
            downloading: None,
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
                        let models = value
                            .get("models")
                            .and_then(Value::as_array)
                            .map(|items| items.iter().filter_map(parse_model).collect())
                            .unwrap_or_default();
                        TaskEvent::ModelsLoaded(Ok((selected, models)))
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
        if self.downloading.is_some() {
            return;
        }
        self.downloading = Some(name.clone());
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
                TaskEvent::ModelsLoaded(Ok((selected, models))) => {
                    self.models = models;
                    self.selected_model = selected;
                    self.models_loaded = true;
                    self.models_error = None;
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
                    self.downloading = None;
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

    fn handle_bridge_event(&mut self, value: Value) {
        let kind = value.get("type").and_then(Value::as_str).unwrap_or("");
        match kind {
            "ready" => {
                self.bridge_ready = true;
                self.bridge_error = None;
                self.status = "本地助手已就绪".to_owned();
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
                let content = value
                    .get("content")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim()
                    .to_owned();
                if !content.is_empty() {
                    self.messages.push(UiMessage::AssistantPartial(content));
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
                    self.messages.push(UiMessage::Assistant(content));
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

    fn send_user_message(&mut self) {
        if self.busy || !self.bridge_ready {
            return;
        }
        let text = self.input.trim().to_owned();
        if text.is_empty() {
            return;
        }
        let payload = json!({"type": "user", "text": text});
        if self.send_bridge(payload) {
            self.messages.push(UiMessage::User(text));
            self.input.clear();
            self.busy = true;
            self.status = "已发送，等待本地模型…".to_owned();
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
        }
    }

    fn header(&mut self, ctx: &egui::Context) {
        let mut open_models = false;
        let mut reconnect = false;
        let mut reset = false;
        egui::TopBottomPanel::top("ezhou-ai-header").show(ctx, |ui| {
            ui.add_space(8.0);
            ui.horizontal(|ui| {
                ui.add(egui::Image::new(egui::load::SizedTexture::new(
                    self.logo.id(),
                    egui::vec2(44.0, 44.0),
                )));
                ui.vertical(|ui| {
                    ui.label(RichText::new(APP_TITLE).size(20.0).strong());
                    ui.label(
                        RichText::new("本地模型 · 办公与桌面助手")
                            .size(12.0)
                            .color(Color32::from_gray(110)),
                    );
                });
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if ui.button("模型管理").clicked() {
                        open_models = true;
                    }
                    if ui
                        .add_enabled(!self.busy, egui::Button::new("清空对话"))
                        .clicked()
                    {
                        reset = true;
                    }
                });
            });
            if let Some(error) = &self.bridge_error {
                ui.horizontal(|ui| {
                    ui.colored_label(Color32::from_rgb(170, 40, 40), error);
                    if ui.button("重新连接").clicked() {
                        reconnect = true;
                    }
                });
            }
            if self.models_loaded && self.selected_model.is_empty() {
                ui.horizontal(|ui| {
                    ui.colored_label(
                        Color32::from_rgb(170, 110, 20),
                        "尚未选择本地模型，请先下载并在“模型管理”中选择。",
                    );
                    if ui.button("选择模型").clicked() {
                        open_models = true;
                    }
                });
            }
            ui.add_space(6.0);
        });
        if open_models {
            self.show_models = true;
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
        let mut action = None;
        egui::Window::new("模型管理")
            .open(&mut open)
            .collapsible(false)
            .resizable(false)
            .default_width(500.0)
            .show(ctx, |ui| {
                if !self.models_loaded {
                    ui.horizontal(|ui| {
                        ui.spinner();
                        ui.label("正在读取模型列表…");
                    });
                }
                if let Some(error) = &self.models_error {
                    ui.colored_label(Color32::from_rgb(170, 40, 40), error);
                    if ui.button("重试").clicked() {
                        action = Some(ModelAction::Refresh);
                    }
                }
                if let Some(name) = &self.downloading {
                    ui.horizontal(|ui| {
                        ui.spinner();
                        ui.label(format!("正在下载 {name}…"));
                    });
                }
                ui.separator();
                egui::ScrollArea::vertical()
                    .max_height(360.0)
                    .show(ui, |ui| {
                        for model in &self.models {
                            ui.horizontal(|ui| {
                                ui.vertical(|ui| {
                                    ui.label(RichText::new(&model.label).strong());
                                    ui.label(
                                        RichText::new(format!(
                                            "{} · {}",
                                            model.name,
                                            human_size(model.size)
                                        ))
                                        .size(12.0)
                                        .color(Color32::from_gray(120)),
                                    );
                                });
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if model.selected {
                                            ui.label(
                                                RichText::new("当前使用")
                                                    .color(Color32::from_rgb(30, 130, 80)),
                                            );
                                        } else if model.installed {
                                            if ui.button("使用").clicked() {
                                                action = Some(ModelAction::Use(
                                                    model.name.clone(),
                                                ));
                                            }
                                        } else if self.downloading.is_some() {
                                            ui.add_enabled(
                                                false,
                                                egui::Button::new("下载"),
                                            );
                                        } else if ui.button("下载").clicked() {
                                            action = Some(ModelAction::Download(
                                                model.name.clone(),
                                            ));
                                        }
                                    },
                                );
                            });
                            ui.separator();
                        }
                    });
                ui.label(
                    RichText::new("模型保存在本机，不会上传云端；下载后可离线使用。")
                        .size(12.0)
                        .color(Color32::from_gray(120)),
                );
            });
        self.show_models = open;
        if let Some(action) = action {
            self.handle_model_action(action);
        }
    }

    fn chat_panel(&self, ctx: &egui::Context) {
        egui::CentralPanel::default().show(ctx, |ui| {
            if self.messages.is_empty() {
                ui.vertical_centered(|ui| {
                    ui.add_space(36.0);
                    ui.add(egui::Image::new(egui::load::SizedTexture::new(
                        self.logo.id(),
                        egui::vec2(110.0, 110.0),
                    )));
                    ui.add_space(12.0);
                    ui.label(RichText::new(APP_TITLE).size(24.0).strong());
                    ui.label(
                        RichText::new("本地大模型 · 办公文档 · 桌面操作")
                            .size(14.0)
                            .color(Color32::from_gray(110)),
                    );
                    ui.add_space(18.0);
                    ui.label("可以让我：打开浏览器、生成和编辑表格、处理 Word、读取 PDF、整理文件或执行桌面任务。");
                    ui.label("所有对话和模型都在本机运行。");
                });
                return;
            }
            egui::ScrollArea::vertical()
                .auto_shrink([false, false])
                .stick_to_bottom(true)
                .show(ui, |ui| {
                    for message in &self.messages {
                        render_message(ui, &self.logo, message);
                        ui.add_space(8.0);
                    }
                });
        });
    }

    fn composer(&mut self, ctx: &egui::Context) {
        let mut send = false;
        egui::TopBottomPanel::bottom("ezhou-ai-composer").show(ctx, |ui| {
            ui.add_space(6.0);
            let send_enabled =
                !self.busy && self.bridge_ready && !self.input.trim().is_empty();
            ui.horizontal(|ui| {
                let edit = egui::TextEdit::multiline(&mut self.input)
                    .hint_text("输入办公任务，Ctrl+Enter 发送…")
                    .desired_rows(2)
                    .desired_width((ui.available_width() - 100.0).max(240.0));
                ui.add_enabled(!self.busy, edit);
                ui.vertical(|ui| {
                    if ui
                        .add_enabled(send_enabled, egui::Button::new("发送"))
                        .clicked()
                    {
                        send = true;
                    }
                    ui.label(
                        RichText::new(&self.status)
                            .size(12.0)
                            .color(Color32::from_gray(110)),
                    );
                });
            });
            ui.add_space(4.0);
        });
        if ctx.input(|i| i.modifiers.ctrl && i.key_pressed(egui::Key::Enter))
            && !self.busy
            && self.bridge_ready
            && !self.input.trim().is_empty()
        {
            send = true;
        }
        if send {
            self.send_user_message();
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
}

impl eframe::App for EzhouAiApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        self.poll_bridge();
        self.poll_tasks();

        self.header(ctx);
        self.model_window(ctx);
        self.chat_panel(ctx);
        self.composer(ctx);
        self.confirmation_window(ctx);

        if self.busy || self.downloading.is_some() {
            ctx.request_repaint_after(Duration::from_millis(250));
        }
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

fn render_message(ui: &mut egui::Ui, logo: &egui::TextureHandle, message: &UiMessage) {
    match message {
        UiMessage::User(text) => {
            ui.with_layout(egui::Layout::right_to_left(egui::Align::TOP), |ui| {
                ui.group(|ui| {
                    ui.set_max_width(650.0);
                    ui.add(
                        egui::Label::new(RichText::new(text).size(15.0)).wrap(),
                    );
                });
            });
        }
        UiMessage::Assistant(text) => {
            ui.horizontal(|ui| {
                ui.add(egui::Image::new(egui::load::SizedTexture::new(
                    logo.id(),
                    egui::vec2(24.0, 24.0),
                )));
                ui.vertical(|ui| {
                    ui.label(
                        RichText::new("鄂州品牌网 AI")
                            .size(12.0)
                            .color(Color32::from_gray(110)),
                    );
                    ui.add(
                        egui::Label::new(RichText::new(text).size(15.0)).wrap(),
                    );
                });
            });
        }
        UiMessage::AssistantPartial(text) => {
            ui.label(
                RichText::new(format!("模型思考：{}", truncate_text(text, 1200)))
                    .size(12.0)
                    .color(Color32::from_gray(130)),
            );
        }
        UiMessage::Tool {
            name,
            arguments,
            result,
            ..
        } => {
            ui.group(|ui| {
                ui.label(
                    RichText::new(format!("工具 · {}", tool_label(name))).strong(),
                );
                let pretty = pretty_json(arguments);
                if !pretty.trim().is_empty() {
                    ui.add(
                        egui::Label::new(
                            RichText::new(truncate_text(&pretty, 800))
                                .monospace()
                                .size(12.0)
                                .color(Color32::from_gray(120)),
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
                            .color(Color32::from_gray(100)),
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
            ui.label(
                RichText::new(text)
                    .size(12.0)
                    .color(Color32::from_gray(120)),
            );
        }
        UiMessage::Error(text) => {
            ui.colored_label(Color32::from_rgb(170, 40, 40), text);
        }
    }
}

fn parse_model(value: &Value) -> Option<ModelInfo> {
    Some(ModelInfo {
        name: value.get("name")?.as_str()?.to_owned(),
        label: value
            .get("label")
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
