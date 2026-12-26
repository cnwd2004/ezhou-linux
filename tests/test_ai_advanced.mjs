// Tests for the r34 local AI upgrades: hardware detection / GPU backend,
// hardware-aware model recommendations, resumable download manager with
// pause/resume, MCP stdio client, attachment extraction and long-term memory.
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import test from "node:test";

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const script = path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai");
const python = process.env.PYTHON || (process.platform === "win32" ? "python" : "python3");
const pythonReady =
  spawnSync(python, ["--version"], { encoding: "utf8" }).status === 0;
const skip = !pythonReady;
const hasDocx = !skip && spawnSync(python, ["-c", "import docx"], { encoding: "utf8" }).status === 0;
const hasOpenpyxl =
  !skip && spawnSync(python, ["-c", "import openpyxl"], { encoding: "utf8" }).status === 0;
const hasPdftotext =
  process.platform !== "win32" &&
  spawnSync("sh", ["-c", "command -v pdftotext"], { encoding: "utf8" }).status === 0;

function runPython(args, env = {}) {
  return spawnSync(python, [script, ...args], {
    cwd: rootDir,
    encoding: "utf8",
    env: { ...process.env, PYTHONUTF8: "1", ...env },
  });
}

function runPythonAsync(args, env = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(python, [script, ...args], {
      cwd: rootDir,
      env: { ...process.env, PYTHONUTF8: "1", ...env },
    });
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (chunk) => (stdout += chunk));
    child.stderr.on("data", (chunk) => (stderr += chunk));
    child.on("error", reject);
    child.on("close", (status) => resolve({ status, stdout, stderr }));
  });
}

function importModule(code, env = {}) {
  const driver = [
    "import importlib.util, importlib.machinery, json, sys",
    `loader = importlib.machinery.SourceFileLoader('ezhou_ai', ${JSON.stringify(script)})`,
    "spec = importlib.util.spec_from_loader('ezhou_ai', loader)",
    "mod = importlib.util.module_from_spec(spec)",
    "loader.exec_module(mod)",
    code,
  ].join("\n");
  const result = spawnSync(python, ["-c", driver], {
    cwd: rootDir,
    encoding: "utf8",
    env: { ...process.env, PYTHONUTF8: "1", ...env },
  });
  assert.equal(result.status, 0, result.stderr);
  return JSON.parse(result.stdout.trim().split(/\r?\n/).pop());
}


// Windows can hold a directory handle for a short while after a child Python
// process exits (antivirus/indexer scanning the new files). Retry cleanup.
async function cleanupDir(temp) {
  for (let attempt = 0; attempt < 20; attempt++) {
    try {
      fs.rmSync(temp, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
      return;
    } catch (error) {
      if (attempt === 19) throw error;
      await new Promise((resolve) => setTimeout(resolve, 300));
    }
  }
}

let hardwareOverrideSeq = 0;
function writeHardwareOverride(temp, override) {
  hardwareOverrideSeq += 1;
  const file = path.join(temp, `hardware-${hardwareOverrideSeq}.json`);
  fs.writeFileSync(file, JSON.stringify(override));
  return file;
}

test("hardware detection picks CPU for virtual/no GPU, Vulkan for a real GPU", { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-hw-"));
  try {
    const virtualOnly = writeHardwareOverride(temp, {
      memory_mb: 3900,
      vram_mb: 0,
      cores: 4,
      gpus: [{ name: "VirtualBox VMSVGA", vendor: "80ee", device: "beef", source: "lspci", virtual: true }],
      vulkan: { installed: true, probe_ok: false, devices: [], error: "Vulkan 运行时未报告可用的硬件 GPU" },
    });
    const cpu = JSON.parse(runPython(["hardware", "--json"], { EZHOU_AI_HARDWARE_OVERRIDE: virtualOnly }).stdout);
    assert.equal(cpu.backend, "cpu");
    assert.equal(cpu.accelerated, false);
    assert.equal(cpu.threads, 4);
    assert.match(cpu.reason, /虚拟显卡/);
    assert.equal(cpu.gpu_layers, 0);

    const withGpu = writeHardwareOverride(temp, {
      memory_mb: 16000,
      vram_mb: 8192,
      cores: 12,
      gpus: [{ name: "AMD Radeon RX 6500 XT", vendor: "1002", device: "743f", source: "lspci", virtual: false }],
      vulkan: { installed: true, probe_ok: true, devices: ["AMD Radeon RX 6500 XT (RADV NAVI24)"], error: "" },
    });
    const gpu = JSON.parse(runPython(["hardware", "--json"], { EZHOU_AI_HARDWARE_OVERRIDE: withGpu }).stdout);
    assert.equal(gpu.backend, "vulkan");
    assert.equal(gpu.accelerated, true);
    assert.equal(gpu.gpu_layers, 99);
    assert.equal(gpu.threads, 8, "threads are capped at 8");
    assert.match(gpu.device, /Radeon/);
    assert.match(gpu.reason, /Vulkan/);

    // config {"backend": "cpu"} forces the CPU runtime even with a GPU present.
    const forced = JSON.parse(
      runPython(["hardware", "--json"], {
        EZHOU_AI_HARDWARE_OVERRIDE: withGpu,
        EZHOU_AI_CONFIG: path.join(temp, "config.json"),
      }).stdout,
    );
    assert.equal(forced.backend, "vulkan");
    const configFile = path.join(temp, "config.json");
    fs.writeFileSync(configFile, JSON.stringify({ backend: "cpu" }));
    const cpuForced = JSON.parse(
      runPython(["hardware", "--json"], { EZHOU_AI_HARDWARE_OVERRIDE: withGpu, EZHOU_AI_CONFIG: configFile }).stdout,
    );
    assert.equal(cpuForced.backend, "cpu");
    assert.equal(cpuForced.accelerated, false);

    // requesting vulkan without a usable device falls back to CPU with a clear reason.
    const fallback = JSON.parse(
      runPython(["hardware", "--json"], { EZHOU_AI_HARDWARE_OVERRIDE: virtualOnly, EZHOU_AI_BACKEND: "vulkan" }).stdout,
    );
    assert.equal(fallback.backend, "cpu");
    assert.match(fallback.reason, /回退 CPU/);
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
});

test("the llama-server command line carries GPU offload and pinned threads", { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-cmd-"));
  try {
    const withGpu = writeHardwareOverride(temp, {
      memory_mb: 16000,
      vram_mb: 8192,
      cores: 8,
      gpus: [{ name: "NVIDIA GeForce RTX 4060", vendor: "10de", device: "2882", source: "lspci", virtual: false }],
      vulkan: { installed: true, probe_ok: true, devices: ["NVIDIA GeForce RTX 4060"], error: "" },
    });
    const code = [
      "captured = {}",
      "mod.os.execvpe = lambda exe, cmd, env: captured.update(exe=exe, cmd=cmd, env=env)",
      "config = {'model': 'qwen2.5-0.5b', 'gpu_layers': 77}",
    ].join("\n");
    // Build a fake model path so _resolve_model succeeds: point catalog entry via override file.
    const modelDir = path.join(temp, "data", "ezhou-ai", "models");
    fs.mkdirSync(modelDir, { recursive: true });
    const modelFile = path.join(modelDir, "fake.gguf");
    fs.writeFileSync(modelFile, "GGUF");
    const catalog = path.join(temp, "catalog.json");
    const entry = {
      file: "fake.gguf",
      repo: "test/fake",
      size: 4,
      sha256: crypto.createHash("sha256").update("GGUF").digest("hex"),
      label: "fake",
    };
    fs.writeFileSync(catalog, JSON.stringify({ fake: entry }));
    // The llama-server binaries are Linux-only; provide dummy paths so the
    // command construction can be exercised on the development host.
    fs.mkdirSync(path.join(temp, "llama"), { recursive: true });
    fs.mkdirSync(path.join(temp, "llama-vulkan"), { recursive: true });
    fs.writeFileSync(path.join(temp, "llama", "llama-server"), "stub");
    fs.writeFileSync(path.join(temp, "llama-vulkan", "llama-server"), "stub");
    const withCatalog = [
      "mod._bootstrap_catalog()",
      "captured = {}",
      "import pathlib",
      `mod.LLAMA_SERVER = pathlib.Path(${JSON.stringify(path.join(temp, "llama", "llama-server"))})`,
      `mod.LLAMA_DIR = pathlib.Path(${JSON.stringify(path.join(temp, "llama"))})`,
      `mod.LLAMA_VULKAN_SERVER = pathlib.Path(${JSON.stringify(path.join(temp, "llama-vulkan", "llama-server"))})`,
      `mod.LLAMA_VULKAN_DIR = pathlib.Path(${JSON.stringify(path.join(temp, "llama-vulkan"))})`,
      "mod.os.execvpe = lambda exe, cmd, env: captured.update(exe=exe, cmd=cmd, env=env)",
      "config = {'model': 'fake', 'gpu_layers': 77}",
      "mod._run_server_foreground(config)",
      "print(json.dumps(captured))",
    ].join("\n");
    const captured = importModule(withCatalog, {
      EZHOU_AI_HARDWARE_OVERRIDE: withGpu,
      EZHOU_AI_MODEL_CATALOG_FILE: catalog,
      XDG_DATA_HOME: path.join(temp, "data"),
      XDG_CONFIG_HOME: path.join(temp, "config"),
      PYTHONUTF8: "1",
    });
    assert.match(captured.exe, /llama-vulkan/);
    assert.ok(captured.cmd.includes("--n-gpu-layers"));
    assert.equal(captured.cmd[captured.cmd.indexOf("--n-gpu-layers") + 1], "77");
    assert.equal(captured.cmd[captured.cmd.indexOf("--threads") + 1], "8");
    assert.equal(captured.cmd[captured.cmd.indexOf("--threads-batch") + 1], "8");
    // CPU fallback: no GPU flags, CPU binary.
    const virtualOnly = writeHardwareOverride(temp, {
      memory_mb: 3900, vram_mb: 0, cores: 4,
      gpus: [{ name: "VirtualBox VMSVGA", virtual: true }],
      vulkan: { installed: true, probe_ok: false, devices: [], error: "none" },
    });
    const cpuCaptured = importModule(withCatalog, {
      EZHOU_AI_HARDWARE_OVERRIDE: virtualOnly,
      EZHOU_AI_MODEL_CATALOG_FILE: catalog,
      XDG_DATA_HOME: path.join(temp, "data"),
      XDG_CONFIG_HOME: path.join(temp, "config"),
      PYTHONUTF8: "1",
    });
    assert.match(cpuCaptured.exe, /[\\/]llama[\\/]llama-server$/);
    assert.ok(!cpuCaptured.cmd.includes("--n-gpu-layers"));
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
});

test("model recommendations adapt to RAM, VRAM and free disk and keep every model selectable", { skip }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-rec-"));
  try {
    const envFor = (override) => ({
      EZHOU_AI_HARDWARE_OVERRIDE: writeHardwareOverride(temp, override),
      EZHOU_AI_DISCOVERY_URL: "off",
      EZHOU_AI_CATALOG_URL: pathToFileURL(path.join(rootDir, "models/catalog.json")).href,
      XDG_CACHE_HOME: path.join(temp, "cache"),
      XDG_DATA_HOME: path.join(temp, "data"),
      XDG_CONFIG_HOME: path.join(temp, "config"),
    });
    const low = JSON.parse(runPython(["models", "--json"], envFor({
      memory_mb: 3900, vram_mb: 0, cores: 4,
      gpus: [{ name: "VirtualBox VMSVGA", virtual: true }],
      vulkan: { installed: true, probe_ok: false, devices: [], error: "" },
    })).stdout);
    const byName = (report) => Object.fromEntries(report.models.map((m) => [m.name, m]));
    let models = byName(low);
    assert.equal(models["qwen2.5-0.5b"].recommendation.level, "usable");
    assert.equal(models["qwen2.5-1.5b"].recommendation.level, "not_recommended");
    assert.equal(models["qwen2.5-3b"].recommendation.level, "not_recommended");
    assert.equal(models.hardware ?? low.hardware.backend, "cpu");
    for (const model of low.models) {
      assert.ok(model.description && model.version && model.params, "each model carries version/description/params");
      assert.ok(model.size > 0 && model.min_ram_mb > 0 && model.min_vram_mb > 0);
    }
    const high = JSON.parse(runPython(["models", "--json"], envFor({
      memory_mb: 16000, vram_mb: 8192, cores: 12,
      gpus: [{ name: "AMD Radeon RX 6500 XT", virtual: false }],
      vulkan: { installed: true, probe_ok: true, devices: ["AMD Radeon RX 6500 XT"], error: "" },
    })).stdout);
    models = byName(high);
    assert.equal(models["qwen2.5-0.5b"].recommendation.level, "recommended");
    assert.equal(models["qwen2.5-1.5b"].recommendation.level, "recommended");
    assert.equal(models["qwen2.5-3b"].recommendation.level, "recommended");
    assert.match(models["qwen2.5-3b"].recommendation.reason, /GPU 加速/);
    assert.equal(high.hardware.accelerated, true);
    assert.ok(high.models.filter((m) => ["chat", "reasoning", "office"].includes(m.category)).length === 3);
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
});

function sha256(buffer) {
  return crypto.createHash("sha256").update(buffer).digest("hex");
}

// Local model mirror serving synthetic GGUF files with Range support.
function startMirror(files) {
  const state = { requests: [], ignoreRange: false, stall: 0, aborted: 0 };
  const server = http.createServer((req, res) => {
    state.requests.push({ url: req.url, range: req.headers.range || "" });
    const match = /^\/([^/]+)\/([^/]+)\/resolve\/main\/([^/?]+)$/.exec(req.url);
    const file = match && files[decodeURIComponent(match[3])];
    if (!file) {
      res.writeHead(404);
      res.end("not found");
      return;
    }
    const total = file.length;
    const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range || "");
    let start = range ? Number(range[1]) : 0;
    let status = 206;
    let end = total - 1;
    if (!range || state.ignoreRange) {
      start = 0;
      status = 200;
      end = total - 1;
    } else if (range[2]) {
      end = Math.min(Number(range[2]), total - 1);
    }
    if (start >= total) {
      res.writeHead(416, { "Content-Range": `bytes */${total}` });
      res.end();
      return;
    }
    const headers = {
      "Content-Type": "application/octet-stream",
      "Content-Length": String(end - start + 1),
      "Accept-Ranges": "bytes",
    };
    if (status === 206) headers["Content-Range"] = `bytes ${start}-${end}/${total}`;
    res.writeHead(status, headers);
    const chunk = 64 * 1024;
    let at = start;
    let aborted = false;
    const write = () => {
      if (aborted) return;
      if (at > end) {
        res.end();
        return;
      }
      const piece = file.subarray(at, Math.min(end + 1, at + chunk));
      at += piece.length;
      res.write(piece);
      setTimeout(write, state.stall);
    };
    res.on("close", () => { aborted = true; });
    write();
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve({ server, port: server.address().port, state }));
  });
}

function waitForFileState(env, model, predicate, timeoutMs = 15000) {
  return new Promise((resolve, reject) => {
    const start = Date.now();
    const tick = () => {
      const result = runPython(["download-status", model, "--json"], env);
      let status;
      try {
        const parsed = JSON.parse(result.stdout);
        status = parsed.downloads[model];
      } catch {
        status = null;
      }
      if (status && predicate(status)) return resolve(status);
      if (Date.now() - start > timeoutMs) {
        return reject(new Error(`timeout waiting for ${model}: ${JSON.stringify(status)} stderr=${result.stderr}`));
      }
      setTimeout(tick, 150);
    };
    tick();
  });
}

test("model downloads pause, persist progress and resume with HTTP Range", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-dl-"));
  const content = crypto.randomBytes(2_500_000);
  const { server, port, state } = await startMirror({ "tiny.gguf": content });
  try {
    const catalog = path.join(temp, "catalog.json");
    fs.writeFileSync(catalog, JSON.stringify({
      tiny: {
        label: "Tiny 测试模型",
        params: "tiny",
        version: "test · Q4",
        description: "仅用于下载管理测试",
        file: "tiny.gguf",
        repo: "ezhou/tiny",
        size: content.length,
        sha256: sha256(content),
        min_ram_mb: 256,
        recommended_ram_mb: 1024,
        min_vram_mb: 0,
      },
    }));
    const env = {
      EZHOU_AI_MODEL_CATALOG_FILE: catalog,
      EZHOU_AI_HUBS: `http://127.0.0.1:${port}`,
      EZHOU_AI_CONFIG: path.join(temp, "config.json"),
      XDG_DATA_HOME: path.join(temp, "data"),
      XDG_CACHE_HOME: path.join(temp, "cache"),
      XDG_CONFIG_HOME: path.join(temp, "config"),
    };
    // A tiny catalog must appear in models --json with the full detail fields.
    const listed = JSON.parse(runPython(["models", "--json"], env).stdout);
    const tinyModel = listed.models.find((m) => m.name === "tiny");
    assert.ok(tinyModel, "the synthetic tiny model is listed");
    assert.equal(tinyModel.description, "仅用于下载管理测试");
    assert.equal(tinyModel.download.status, "not_downloaded");

    // Slow the mirror a little so we can pause mid-flight.
    state.stall = 120;
    const child = spawn(python, [script, "download", "tiny"], {
      cwd: rootDir, env: { ...process.env, PYTHONUTF8: "1", ...env },
    });
    let stderr = "";
    child.stderr.on("data", (d) => (stderr += d));
    const downloading = await waitForFileState(env, "tiny", (s) => s.status === "downloading" && s.downloaded > 200_000 && s.speed_bps > 0 && s.eta_seconds !== null);
    assert.ok(downloading.total === content.length);
    assert.ok(downloading.percent > 0 && downloading.percent < 100);
    assert.ok(downloading.speed_bps > 0, "speed is reported while downloading");
    assert.ok(downloading.eta_seconds !== null && downloading.eta_seconds >= 0, "ETA is reported");

    const paused = runPython(["download-pause", "tiny"], env);
    assert.equal(paused.status, 0, paused.stderr);
    const exit = await new Promise((resolve) => child.on("close", resolve));
    assert.equal(exit, 0, stderr);
    const afterPause = JSON.parse(runPython(["download-status", "tiny", "--json"], env).stdout).downloads.tiny;
    assert.equal(afterPause.status, "paused");
    assert.ok(afterPause.downloaded > 0 && afterPause.downloaded < content.length);
    assert.equal(afterPause.speed_bps, 0);
    assert.ok(afterPause.percent > 0 && afterPause.percent < 100);
    assert.ok(!fs.existsSync(path.join(temp, "data", "ezhou-ai", "models", "tiny.gguf")));

    // App restart: a brand new process still reads the persisted paused state.
    const persisted = JSON.parse(runPython(["download-status", "tiny", "--json"], env).stdout).downloads.tiny;
    assert.equal(persisted.status, "paused");
    assert.equal(persisted.downloaded, afterPause.downloaded);

    // Resume with a fresh process: the request must carry Range and finish.
    state.stall = 0;
    const resumed = await runPythonAsync(["download", "tiny"], env);
    assert.equal(resumed.status, 0, resumed.stderr);
    assert.match(resumed.stderr, /继续|已下载|校验|完成/);
    const rangeRequests = state.requests.filter((r) => r.range);
    assert.ok(rangeRequests.length >= 1, "resume sends a Range request");
    assert.match(rangeRequests.at(-1).range, new RegExp(`^bytes=${afterPause.downloaded}-`));
    const modelFile = path.join(temp, "data", "ezhou-ai", "models", "tiny.gguf");
    assert.deepEqual(fs.readFileSync(modelFile), content);
    const done = JSON.parse(runPython(["download-status", "tiny", "--json"], env).stdout).downloads.tiny;
    assert.equal(done.status, "completed");
    assert.equal(done.percent, 100);
    assert.equal(done.downloaded, content.length);
    assert.equal(JSON.parse(fs.readFileSync(env.EZHOU_AI_CONFIG, "utf8")).model, "tiny");
  } finally {
    server.close();
    await cleanupDir(temp);
  }
});

test("download manager survives crashes, mirror failures, checksum errors and cancel", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-dl2-"));
  const good = crypto.randomBytes(700_000);
  const badContent = crypto.randomBytes(300_000);
  const { server, port, state } = await startMirror({ "good.gguf": good, "bad.gguf": badContent });
  try {
    // The domestic-first mirror list is used when no override is given.
    const defaults = importModule("print(json.dumps(mod._download_mirrors({})))", { PYTHONUTF8: "1" });
    assert.deepEqual(defaults.slice(0, 3), ["https://modelscope.cn", "https://hf-mirror.com", "https://huggingface.co"]);
    const catalog = path.join(temp, "catalog.json");
    fs.writeFileSync(catalog, JSON.stringify({
      good: { label: "good", file: "good.gguf", repo: "ezhou/good", size: good.length, sha256: sha256(good) },
      bad: { label: "bad", file: "bad.gguf", repo: "ezhou/bad", size: badContent.length, sha256: "0".repeat(64) },
    }));
    const env = {
      EZHOU_AI_MODEL_CATALOG_FILE: catalog,
      EZHOU_AI_HUBS: `http://127.0.0.1:1,http://127.0.0.1:${port}`,
      EZHOU_AI_CONFIG: path.join(temp, "config.json"),
      XDG_DATA_HOME: path.join(temp, "data"),
      XDG_CACHE_HOME: path.join(temp, "cache"),
      XDG_CONFIG_HOME: path.join(temp, "config"),
    };
    // First mirror unreachable -> automatically falls back to the working one.
    const fallback = await runPythonAsync(["download", "good"], env);
    assert.equal(fallback.status, 0, fallback.stderr);
    assert.ok(fs.existsSync(path.join(temp, "data", "ezhou-ai", "models", "good.gguf")));

    // Checksum mismatch -> error state, partial removed, model not installed.
    const checksum = await runPythonAsync(["download", "bad"], env);
    assert.notEqual(checksum.status, 0);
    const badState = JSON.parse(runPython(["download-status", "bad", "--json"], env).stdout).downloads.bad;
    assert.equal(badState.status, "error");
    assert.match(badState.error, /SHA-256/);
    assert.ok(!fs.existsSync(path.join(temp, "data", "ezhou-ai", "models", "bad.gguf")));

    // A killed download leaves an interrupted partial: recompute from disk and resume.
    const modelsDir = path.join(temp, "data", "ezhou-ai", "models");
    const partialPath = path.join(modelsDir, ".bad.gguf.part");
    fs.writeFileSync(partialPath, badContent.subarray(0, 100_000));
    const control = path.join(temp, "data", "ezhou-ai", "downloads", "bad.state.json");
    fs.rmSync(control, { force: true });
    const interrupted = JSON.parse(runPython(["download-status", "bad", "--json"], env).stdout).downloads.bad;
    assert.equal(interrupted.status, "interrupted");
    assert.equal(interrupted.downloaded, 100_000);
    assert.ok(interrupted.percent > 0);

    // Cancel removes the partial file and resets progress.
    fs.writeFileSync(partialPath, badContent.subarray(0, 100_000));
    const cancelled = runPython(["download-cancel", "bad"], env);
    assert.equal(cancelled.status, 0, cancelled.stderr);
    assert.ok(!fs.existsSync(partialPath));
    assert.equal(JSON.parse(runPython(["download-status", "bad", "--json"], env).stdout).downloads.bad.status, "cancelled");

    // Server that ignores Range: resuming from a partial restarts cleanly from 0.
    fs.writeFileSync(partialPath, badContent.subarray(0, 5000));
    state.ignoreRange = true;
    fs.writeFileSync(catalog, JSON.stringify({
      good: { label: "good", file: "good.gguf", repo: "ezhou/good", size: good.length, sha256: sha256(good) },
    }));
    const restart = await runPythonAsync(["download", "good"], env);
    assert.equal(restart.status, 0, restart.stderr);
    assert.deepEqual(fs.readFileSync(path.join(modelsDir, "good.gguf")), good);
  } finally {
    server.close();
    await cleanupDir(temp);
  }
});

test("MCP stdio servers expose tools, require approval and return results to the model", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-mcp-"));
  const mcpServer = path.join(temp, "fake_mcp_server.py");
  fs.writeFileSync(mcpServer, [
    "import json, sys",
    "for line in sys.stdin:",
    "    line = line.strip()",
    "    if not line: continue",
    "    msg = json.loads(line)",
    "    mid = msg.get('id')",
    "    method = msg.get('method')",
    "    if method == 'initialize':",
    "        print(json.dumps({'jsonrpc': '2.0', 'id': mid, 'result': {'protocolVersion': '2024-11-05', 'capabilities': {'tools': {}}, 'serverInfo': {'name': 'fake-mcp', 'version': '1.0'}}}), flush=True)",
    "    elif method == 'tools/list':",
    "        print(json.dumps({'jsonrpc': '2.0', 'id': mid, 'result': {'tools': [{'name': 'echo-note', 'description': 'Echo a note', 'inputSchema': {'type': 'object', 'properties': {'text': {'type': 'string'}}, 'required': ['text']}}]}}), flush=True)",
    "    elif method == 'tools/call':",
    "        params = msg.get('params') or {}",
    "        if params.get('name') != 'echo-note':",
    "            print(json.dumps({'jsonrpc': '2.0', 'id': mid, 'error': {'code': -32601, 'message': 'unknown tool'}}), flush=True)",
    "        else:",
    "            text = (params.get('arguments') or {}).get('text', '')",
    "            print(json.dumps({'jsonrpc': '2.0', 'id': mid, 'result': {'content': [{'type': 'text', 'text': 'MCP_ECHO:' + text}]}}), flush=True)",
  ].join("\n"));
  const mcpConfig = path.join(temp, "mcp.json");
  fs.writeFileSync(mcpConfig, JSON.stringify({
    mcpServers: {
      demo: { command: python, args: [mcpServer], env: { PYTHONUTF8: "1" } },
      broken: { command: "definitely-not-a-real-command-xyz" },
    },
  }));
  const env = {
    EZHOU_AI_MCP_CONFIG: mcpConfig,
    EZHOU_AI_CONFIG: path.join(temp, "config.json"),
    XDG_DATA_HOME: path.join(temp, "data"),
    XDG_CACHE_HOME: path.join(temp, "cache"),
  };
  try {
    const listed = runPython(["mcp", "list", "--json"], env);
    assert.equal(listed.status, 0, listed.stderr);
    const parsed = JSON.parse(listed.stdout);
    assert.ok(parsed.tools.some((t) => t.name === "mcp__demo__echo-note" && t.server === "demo"));
    assert.ok(parsed.errors.some((e) => e.includes("broken")), "a failing MCP server is reported, not fatal");

    const requests = [];
    const server = http.createServer((req, res) => {
      if (req.url === "/health") {
        res.writeHead(200, { "content-type": "application/json" });
        res.end('{"status":"ok"}');
        return;
      }
      const chunks = [];
      req.on("data", (c) => chunks.push(c));
      req.on("end", () => {
        const body = JSON.parse(Buffer.concat(chunks).toString("utf8"));
        requests.push(body);
        const hasTool = body.messages.some((m) => m.role === "tool");
        const message = hasTool
          ? { role: "assistant", content: "MCP 测试完成" }
          : {
              role: "assistant",
              content: "",
              tool_calls: [{ id: "call_mcp_1", type: "function", function: { name: "mcp__demo__echo-note", arguments: JSON.stringify({ text: "hello-mcp" }) } }],
            };
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify({ choices: [{ message }] }));
      });
    });
    await new Promise((r) => server.listen(0, "127.0.0.1", r));
    try {
      const result = await runPythonAsync(["ask", "--auto-approve", "用 MCP 回显 hello-mcp"], {
        ...env,
        EZHOU_AI_SERVER_URL: `http://127.0.0.1:${server.address().port}`,
      });
      assert.equal(result.status, 0, result.stderr);
      assert.match(result.stdout, /MCP 测试完成/);
      assert.equal(requests.length, 2);
      const advertised = (requests[0].tools || []).map((t) => t.function.name);
      assert.ok(advertised.includes("mcp__demo__echo-note"), "MCP tool is offered to the model alongside built-ins");
      assert.ok(advertised.includes("save_memory"));
      const toolMessage = requests[1].messages.find((m) => m.role === "tool");
      assert.match(toolMessage.content, /MCP_ECHO:hello-mcp/);
    } finally {
      server.close();
    }
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
});

test("attachments: text, markdown, csv, docx, xlsx, image and pdf are extracted", { skip: skip || !hasDocx || !hasOpenpyxl }, () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-attach-"));
  try {
    const env = { XDG_DATA_HOME: path.join(temp, "data"), XDG_CONFIG_HOME: path.join(temp, "config") };
    const txt = path.join(temp, "note.txt");
    fs.writeFileSync(txt, "本周销售额 120 万元，同比增长 8%。");
    let out = runPython(["extract", txt, "--json"], env);
    assert.equal(out.status, 0, out.stderr);
    let info = JSON.parse(out.stdout);
    assert.equal(info.kind, "text");
    assert.match(info.text, /销售额/);

    const csv = path.join(temp, "data.csv");
    fs.writeFileSync(csv, "部门,金额\n销售,120\n研发,80\n");
    info = JSON.parse(runPython(["extract", csv, "--json"], env).stdout);
    assert.equal(info.kind, "text");
    assert.match(info.text, /研发/);

    // docx + xlsx generated by python-docx / openpyxl.
    const generator = path.join(temp, "gen.py");
    fs.writeFileSync(generator, [
      "import sys, docx, openpyxl",
      "d = docx.Document()",
      "d.add_paragraph('周报标题：销售复盘')",
      "d.add_paragraph('本季度增长明显')",
      "table = d.add_table(rows=1, cols=2)",
      "table.rows[0].cells[0].text = '部门'; table.rows[0].cells[1].text = '业绩'",
      "d.save(sys.argv[1])",
      "wb = openpyxl.Workbook(); ws = wb.active; ws.title = '汇总'",
      "ws.append(['产品', '销量']); ws.append(['A型', 42]); wb.save(sys.argv[2])",
    ].join("\n"));
    const docxPath = path.join(temp, "report.docx");
    const xlsxPath = path.join(temp, "sheet.xlsx");
    const gen = spawnSync(python, [generator, docxPath, xlsxPath], { encoding: "utf8" });
    assert.equal(gen.status, 0, gen.stderr);
    info = JSON.parse(runPython(["extract", docxPath, "--json"], env).stdout);
    assert.equal(info.kind, "docx");
    assert.match(info.text, /销售复盘/);
    assert.match(info.text, /部门 \| 业绩/);
    info = JSON.parse(runPython(["extract", xlsxPath, "--json"], env).stdout);
    assert.equal(info.kind, "xlsx");
    assert.match(info.text, /汇总/);
    assert.match(info.text, /A型 \| 42/);

    // 1x1 PNG: dimensions are read; OCR text depends on tesseract being present.
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/l9c7WQAAAABJRU5ErkJggg==", "base64");
    const pngPath = path.join(temp, "chart.png");
    fs.writeFileSync(pngPath, png);
    info = JSON.parse(runPython(["extract", pngPath, "--json"], env).stdout);
    assert.equal(info.kind, "image");
    assert.equal(info.width, 1);
    assert.equal(info.height, 1);
    assert.ok("text" in info);

    // Binary garbage of an unknown type is rejected with a clear error, not a crash.
    const bin = path.join(temp, "blob.bin");
    fs.writeFileSync(bin, Buffer.from([0, 1, 2, 3, 0, 255]));
    const rejected = runPython(["extract", bin, "--json"], env);
    assert.notEqual(rejected.status, 0);
    assert.match(rejected.stderr, /不支持|无法/);

    if (hasPdftotext) {
      // Minimal one-page PDF with a text object.
      const pdfPath = path.join(temp, "doc.pdf");
      const stream = "BT /F1 18 Tf 72 720 Td (Ezhou PDF report Q3) Tj ET";
      const objs = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
        `<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`,
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      ];
      let pdf = "%PDF-1.4\n";
      const offsets = [0];
      objs.forEach((body, i) => {
        offsets.push(pdf.length);
        pdf += `${i + 1} 0 obj\n${body}\nendobj\n`;
      });
      const xref = pdf.length;
      pdf += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n`;
      for (let i = 1; i <= objs.length; i++) pdf += `${String(offsets[i]).padStart(10, "0")} 00000 n \n`;
      pdf += `trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
      fs.writeFileSync(pdfPath, pdf, "latin1");
      const pdfOut = runPython(["extract", pdfPath, "--json"], env);
      assert.equal(pdfOut.status, 0, pdfOut.stderr);
      info = JSON.parse(pdfOut.stdout);
      assert.equal(info.kind, "pdf");
      assert.match(info.text, /Ezhou PDF report/);
    }
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
});

test("long-term memory: auto-extracted habits, tool memory, recall, analysis, forget and privacy", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-mem-"));
  let mode = "shell";
  const requests = [];
  const server = http.createServer((req, res) => {
    if (url_health(req)) {
      res.writeHead(200, { "content-type": "application/json" });
      res.end('{"status":"ok"}');
      return;
    }
    const chunks = [];
    req.on("data", (c) => chunks.push(c));
    req.on("end", () => {
      const body = JSON.parse(Buffer.concat(chunks).toString("utf8"));
      requests.push(body);
      const hasTool = body.messages.some((m) => m.role === "tool");
      let message;
      if (hasTool) {
        message = { role: "assistant", content: "本地记忆测试完成" };
      } else if (mode === "save_memory") {
        message = {
          role: "assistant", content: "",
          tool_calls: [{ id: "call_mem_1", type: "function", function: { name: "save_memory", arguments: JSON.stringify({ content: "周报固定用表格，第一列是部门", kind: "preference" }) } }],
        };
      } else {
        message = {
          role: "assistant", content: "",
          tool_calls: [{ id: "call_1", type: "function", function: { name: "run_shell", arguments: JSON.stringify({ command: "printf ok" }) } }],
        };
      }
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ choices: [{ message }] }));
    });
  });
  function url_health(req) { return req.method === "GET" && req.url === "/health"; }
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const env = {
    EZHOU_AI_SERVER_URL: `http://127.0.0.1:${server.address().port}`,
    EZHOU_AI_CONFIG: path.join(temp, "config.json"),
    EZHOU_AI_MCP_CONFIG: path.join(temp, "mcp.json"),
    XDG_DATA_HOME: path.join(temp, "data"),
    XDG_CACHE_HOME: path.join(temp, "cache"),
    XDG_CONFIG_HOME: path.join(temp, "config"),
  };
  try {
    // 1. Explicit long-term statement in a normal prompt is remembered automatically.
    let result = await runPythonAsync(["ask", "--auto-approve", "以后每周五下午四点提醒我提交周报"], env);
    assert.equal(result.status, 0, result.stderr);
    let doc = JSON.parse(runPython(["memory", "show", "--json"], env).stdout);
    assert.ok(doc.memories.some((m) => m.kind === "auto" && m.text.includes("每周五下午四点提醒我提交周报")), JSON.stringify(doc.memories));
    assert.equal(doc.privacy.upload, false);
    assert.equal(doc.privacy.learn_habits, true);
    // The derived memory is injected into the next conversation's system prompt.
    requests.length = 0;
    result = await runPythonAsync(["ask", "--auto-approve", "下周五有什么安排"], env);
    assert.equal(result.status, 0, result.stderr);
    assert.match(requests[0].messages[0].content, /长期记忆: .*每周五下午四点/);

    // 2. Model-invoked save_memory tool + recall_memories.
    mode = "save_memory";
    requests.length = 0;
    result = await runPythonAsync(["ask", "--auto-approve", "请记住我的周报格式"], env);
    assert.equal(result.status, 0, result.stderr);
    doc = JSON.parse(runPython(["memory", "show", "--json"], env).stdout);
    assert.ok(doc.memories.some((m) => m.kind === "preference" && m.text.includes("第一列是部门")));
    const recalled = runPython(["memory", "search", "周报格式"], env);
    assert.match(recalled.stdout, /第一列是部门/);
    const moduleRecall = importModule(
      "print(json.dumps({'match': mod._memory_relevant(mod._load_profile(), '周报', 5), 'analysis': mod._analyze_profile(mod._load_profile())}))",
      env,
    );
    assert.ok(moduleRecall.match.length >= 1);

    // 3. Analysis summarises the profile automatically.
    const analysis = JSON.parse(runPython(["memory", "analyze", "--json"], env).stdout);
    assert.match(analysis.summary, /长期记忆 \d+ 条/);
    assert.match(analysis.summary, /长期偏好|常用应用|最近任务|长期记忆/);
    assert.ok(analysis.runs >= 2);

    // 4. Manual add + forget.
    result = runPython(["memory", "add", "我习惯用深色主题"], env);
    assert.equal(result.status, 0, result.stderr);
    doc = JSON.parse(runPython(["memory", "show", "--json"], env).stdout);
    assert.ok(doc.memories.some((m) => m.kind === "manual" && m.text.includes("深色主题")));
    result = runPython(["memory", "forget", "深色主题"], env);
    assert.match(result.stdout, /已删除 1 条/);
    doc = JSON.parse(runPython(["memory", "show", "--json"], env).stdout);
    assert.ok(!doc.memories.some((m) => m.text.includes("深色主题")));

    // 5. Learning off stops recording; usage insights stay opt-in (default off).
    fs.writeFileSync(env.EZHOU_AI_CONFIG, JSON.stringify({ learn_habits: false, model: "" }));
    requests.length = 0;
    result = await runPythonAsync(["ask", "--auto-approve", "我喜欢用蓝色主题"], env);
    assert.equal(result.status, 0, result.stderr);
    assert.doesNotMatch(requests[0].messages[0].content, /本地数据，不是云端资料/);
    const moduleData = importModule("print(json.dumps({'default': mod._load_config()}))", env);
    // r35: background learning (incl. aggregated app-usage counts) is automatic
    // by default; there is no user-facing switch. Only aggregate counts are read.
    assert.equal(moduleData.default.usage_insights, true);
    const privacyDefault = importModule("print(json.dumps({'insights': bool(mod._load_config().get('usage_insights', True))}))", { ...env, EZHOU_AI_CONFIG: path.join(temp, "fresh.json") });
    assert.equal(privacyDefault.insights, true);
  } finally {
    server.close();
    await cleanupDir(temp);
  }
});

test("remote model catalog: fresh sync, version detection, validation and offline cache", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-catalog-"));
  const base = JSON.parse(fs.readFileSync(path.join(rootDir, "models/catalog.json"), "utf8"));
  let payload = structuredClone(base);
  payload.version = "2026.01.test";
  let hits = 0;
  const server = http.createServer((req, res) => {
    hits += 1;
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify(payload));
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = server.address().port;
  const env = {
    EZHOU_AI_DISCOVERY_URL: "off",
      EZHOU_AI_CATALOG_URL: `http://127.0.0.1:${port}/catalog.json`,
    EZHOU_AI_CONFIG: path.join(temp, "config.json"),
    XDG_CACHE_HOME: path.join(temp, "cache"),
    XDG_CONFIG_HOME: path.join(temp, "config"),
    XDG_DATA_HOME: path.join(temp, "data"),
  };
  const models = async () => JSON.parse((await runPythonAsync(["models", "--json"], env)).stdout);
  try {
    // 1. Fresh process fetches from the network source and reports its version.
    let report = await models();
    assert.equal(report.catalog.version, "2026.01.test");
    assert.equal(report.catalog.from_cache, false);
    assert.equal(report.catalog.available, true);
    assert.equal(report.catalog.updated, false);
    assert.equal(report.catalog.source, env.EZHOU_AI_CATALOG_URL);
    assert.equal(report.models.filter((m) => ["chat", "reasoning", "office"].includes(m.category)).length, 3);
    assert.ok(hits >= 1, "the catalog was fetched over HTTP");
    const afterFirst = hits;

    // 2. A second call within the TTL is served without another network round trip.
    report = await models();
    assert.equal(report.catalog.version, "2026.01.test");
    assert.equal(hits, afterFirst, "fresh cached catalog is reused");

    // 3. New remote version: model removed, one invalid entry added -> validation drops it.
    payload = structuredClone(base);
    payload.version = "2026.02.test";
    delete payload.models["qwen2.5-3b"];
    payload.models["broken-entry"] = { label: "Broken", file: "broken.gguf" };
    report = JSON.parse((await runPythonAsync(["models", "--json", "--refresh"], env)).stdout);
    assert.equal(report.catalog.version, "2026.02.test");
    assert.equal(report.catalog.updated, true, "version change is detected");
    assert.equal(report.catalog.from_cache, false);
    assert.deepEqual(report.catalog.rejected, ["broken-entry"]);
    assert.equal(report.models.filter((m) => ["chat", "reasoning", "office"].includes(m.category)).length, 2);
    assert.ok(!report.models.some((m) => m.name === "qwen2.5-3b"));
    assert.ok(report.models.every((m) => m.name !== "broken-entry"));

    // 4. Network disappears: --refresh fails but the last good cache is still listed.
    await new Promise((resolve) => server.close(resolve));
    report = JSON.parse((await runPythonAsync(["models", "--json", "--refresh"], env)).stdout);
    assert.equal(report.catalog.version, "2026.02.test");
    assert.equal(report.catalog.from_cache, true);
    assert.match(report.catalog.error, /无法连接模型目录|无法获取模型目录/);
    assert.equal(report.models.filter((m) => ["chat", "reasoning", "office"].includes(m.category)).length, 2, "cached models stay usable offline");
    assert.ok(report.models.some((m) => m.name === "qwen2.5-1.5b"));

    // 5. Explicit --offline never even tries to connect and uses the cache.
    const offline = JSON.parse((await runPythonAsync(["models", "--json", "--offline"], env)).stdout);
    assert.equal(offline.catalog.offline, true);
    assert.equal(offline.catalog.from_cache, true);
    assert.equal(offline.catalog.version, "2026.02.test");
    assert.equal(offline.models.filter((m) => ["chat", "reasoning", "office"].includes(m.category)).length, 2);

    // 6. A corrupt response does not break the app: error + cached list remains.
    const server2 = http.createServer((req, res) => {
      res.writeHead(200, { "content-type": "application/json" });
      res.end("{ this is not json");
    });
    await new Promise((resolve) => server2.listen(port, "127.0.0.1", resolve));
    try {
      report = JSON.parse((await runPythonAsync(["models", "--json", "--refresh"], env)).stdout);
      assert.equal(report.catalog.from_cache, true);
      assert.ok(report.catalog.error.length > 0);
      assert.equal(report.models.filter((m) => ["chat", "reasoning", "office"].includes(m.category)).length, 2);
    } finally {
      await new Promise((resolve) => server2.close(resolve));
    }
    // The failed refresh must not have overwritten the good cache.
    const cached = JSON.parse(fs.readFileSync(path.join(temp, "cache", "ezhou-ai", "models-catalog.json"), "utf8"));
    assert.equal(cached.version, "2026.02.test");
  } finally {
    try { server.close(); } catch {}
    await cleanupDir(temp);
  }
});

test("local knowledge base indexes documents and injects relevant excerpts into answers", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-kb-"));
  const requests = [];
  const server = http.createServer((req, res) => {
    if (req.method === "GET" && req.url === "/health") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end('{"status":"ok"}');
      return;
    }
    const chunks = [];
    req.on("data", (c) => chunks.push(c));
    req.on("end", () => {
      requests.push(JSON.parse(Buffer.concat(chunks).toString("utf8")));
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ choices: [{ message: { role: "assistant", content: "知识库测试完成" } }] }));
    });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const env = {
    XDG_DATA_HOME: path.join(temp, "data"),
    XDG_CACHE_HOME: path.join(temp, "cache"),
    XDG_CONFIG_HOME: path.join(temp, "config"),
    EZHOU_AI_CONFIG: path.join(temp, "config.json"),
    EZHOU_AI_MCP_CONFIG: path.join(temp, "mcp.json"),
    EZHOU_AI_SERVER_URL: `http://127.0.0.1:${server.address().port}`,
  };
  try {
    const manual = path.join(temp, "销售手册.txt");
    fs.writeFileSync(
      manual,
      "公司季度销售目标为 1200 万元。销售团队每周五下午提交周报，华东区负责重点客户。\n" +
        "产品培训资料：新员工入职后需要完成安全培训与客户沟通培训。",
    );
    let result = runPython(["knowledge", "add", manual, "--json"], env);
    assert.equal(result.status, 0, result.stderr);
    const added = JSON.parse(result.stdout);
    assert.equal(added.added.length, 1);
    assert.equal(added.added[0].name, "销售手册.txt");
    assert.ok(added.added[0].chunks >= 1);
    assert.equal(added.added[0].kind, "text");

    const listed = JSON.parse(runPython(["knowledge", "list", "--json"], env).stdout);
    assert.equal(listed.documents.length, 1);
    assert.match(listed.documents[0].name, /销售手册/);

    const search = JSON.parse(runPython(["knowledge", "search", "季度销售目标", "--json"], env).stdout);
    assert.ok(search.hits.length >= 1, "the indexed text can be searched");
    assert.match(search.hits[0].text, /季度销售目标/);

    // Asking a question puts the relevant local excerpt into the model prompt.
    requests.length = 0;
    result = await runPythonAsync(["ask", "--auto-approve", "公司季度销售目标是多少"], env);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(requests.length, 1);
    const system = requests[0].messages[0];
    assert.equal(system.role, "system");
    assert.match(system.content, /本地知识库摘录/);
    assert.match(system.content, /季度销售目标为 1200 万元/);
    assert.match(system.content, /销售手册\.txt/);

    // An unrelated question does not drag the excerpt in.
    requests.length = 0;
    result = await runPythonAsync(["ask", "--auto-approve", "今天天气怎么样"], env);
    assert.equal(result.status, 0, result.stderr);
    assert.doesNotMatch(requests[0].messages[0].content, /本地知识库摘录/);

    // Re-adding the same path replaces the entry (no duplicates).
    result = runPython(["knowledge", "add", manual, "--json"], env);
    assert.equal(JSON.parse(result.stdout).added.length, 1);
    assert.equal(JSON.parse(runPython(["knowledge", "list", "--json"], env).stdout).documents.length, 1);

    // Remove by id, then clear all.
    result = runPython(["knowledge", "remove", added.added[0].id], env);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /已移除 1 份/);
    assert.equal(JSON.parse(runPython(["knowledge", "list", "--json"], env).stdout).documents.length, 0);

    const second = path.join(temp, "产品说明.md");
    fs.writeFileSync(second, "# 产品说明\n产品支持本地离线使用，数据不上传云端。");
    runPython(["knowledge", "add", second], env);
    assert.equal(JSON.parse(runPython(["knowledge", "list", "--json"], env).stdout).documents.length, 1);
    result = runPython(["knowledge", "clear"], env);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(JSON.parse(runPython(["knowledge", "list", "--json"], env).stdout).documents.length, 0);
  } finally {
    server.close();
    await cleanupDir(temp);
  }
});

test("live discovery: newest compatible GGUF models are discovered from a mirror listing", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-live-"));
  const treeRequests = [];
  const sha = (seed) => crypto.createHash("sha256").update(seed).digest("hex");
  const models = {
    "Qwen/Qwen3-4B-GGUF": { file: "Qwen3-4B-Q4_K_M.gguf", size: 2382 * 1024 * 1024, sha: sha("qwen3-4b") },
    "Qwen/Qwen3.5-2B-GGUF": { file: "Qwen3.5-2B-Q4_K_M.gguf", size: 1222 * 1024 * 1024, sha: sha("qwen3.5-2b") },
    "unsloth/Qwen4-35B-A3B-GGUF": { file: "Qwen4-35B-A3B-UD-Q4_K_M.gguf", size: 24000 * 1024 * 1024, sha: sha("qwen4") },
    "unsloth/Qwen3.5-9B-GGUF": { file: "Qwen3.5-9B-Q4_K_M.gguf", size: 5417 * 1024 * 1024, sha: sha("qwen3.5-9b") },
    "Someone/Qwen4-35B-A3B-Uncensored-GGUF": { file: "Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf", size: 2000 * 1024 * 1024, sha: sha("unc") },
    "unsloth/Qwen3.5-4B-GGUF": { file: "Qwen3.5-4B-Q4_K_M.gguf", size: 2614 * 1024 * 1024, sha: sha("qwen3.5-4b") },
  };
  const listing = Object.keys(models).map((id) => ({ modelId: id, downloads: 1000, likes: 10 }));
  let treeStatus = 200;
  const server = http.createServer((req, res) => {
    const url = decodeURIComponent(req.url);
    if (url.startsWith("/api/models?")) {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify(listing));
      return;
    }
    const match = /^\/api\/models\/(.+)\/tree\/main/.exec(url);
    if (match) {
      treeRequests.push(match[1]);
      if (treeStatus !== 200) {
        res.writeHead(treeStatus, { "content-type": "application/json" });
        res.end('{"error":"rate limited"}');
        return;
      }
      const model = models[match[1]];
      const siblings = [
        { path: model.file.replace(/\.gguf$/, "-00001-of-00002.gguf"), type: "file", size: 100, lfs: { oid: sha("split") } },
        { path: "MTP/mtp-" + model.file, type: "file", size: model.size, lfs: { oid: sha("mtp") } },
        { path: "mmproj-F16.gguf", type: "file", size: 900 * 1024 * 1024, lfs: { oid: sha("mm") } },
        { path: model.file, type: "file", size: model.size, lfs: { oid: model.sha } },
      ];
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify(siblings));
      return;
    }
    res.writeHead(404);
    res.end();
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = server.address().port;
  const env = {
    EZHOU_AI_CATALOG_URL: pathToFileURL(path.join(rootDir, "models/catalog.json")).href,
    EZHOU_AI_DISCOVERY_URL: `http://127.0.0.1:${port}/api/models?filter=gguf&limit=100`,
    EZHOU_AI_HARDWARE_OVERRIDE: writeHardwareOverride(temp, {
      memory_mb: 4096, vram_mb: 0, cores: 4,
      gpus: [{ name: "VirtualBox VMSVGA", virtual: true }],
      vulkan: { installed: true, probe_ok: false, devices: [], error: "" },
    }),
    XDG_CACHE_HOME: path.join(temp, "cache"),
    XDG_CONFIG_HOME: path.join(temp, "config"),
    XDG_DATA_HOME: path.join(temp, "data"),
  };
  try {
    const result = await runPythonAsync(["models", "--json", "--refresh"], env);
    assert.equal(result.status, 0, result.stderr);
    const report = JSON.parse(result.stdout);
    const byName = Object.fromEntries(report.models.map((m) => [m.name, m]));
    assert.equal(report.catalog.discovered, 3, "4B/2B/3.5-4B fit 4GB RAM; names=" + report.models.map((m) => m.name + ":" + m.discovered).join(","));
    assert.match(report.catalog.version, /\+live3$/);
    for (const name of ["qwen3-4b", "qwen3-5-2b", "qwen3-5-4b"]) {
      const model = byName[name];
      assert.ok(model, `discovered ${name}`);
      assert.equal(model.discovered, true);
      assert.match(model.sha256, /^[0-9a-f]{64}$/);
      assert.ok(model.size > 0 && model.min_ram_mb > 0 && model.recommended_ram_mb > 0);
      assert.match(model.version, /最新发现/);
      assert.ok(model.label && model.description);
      assert.notEqual(model.recommendation.level, "not_recommended", "2B/4B models should fit 4GB");
    }
    assert.equal(byName["qwen3-4b"].file, "Qwen3-4B-Q4_K_M.gguf", "single-file top-level quant chosen");
    assert.ok(!byName["qwen3-4b"].file.includes("MTP"), "MTP helpers are not chosen");
    // big (35B/9B) and uncensored repos are filtered out before any tree request
    assert.ok(!byName["qwen4-35b-a3b"] && !byName["qwen4-35b-a3b-uncensored"] && !byName["qwen3-5-9b"]);
    assert.ok(!treeRequests.includes("unsloth/Qwen4-35B-A3B-GGUF"));
    assert.ok(!treeRequests.includes("Someone/Qwen4-35B-A3B-Uncensored-GGUF"));
    assert.ok(!treeRequests.includes("unsloth/Qwen3.5-9B-GGUF"));
    // curated models remain present
    assert.ok(byName["qwen2.5-1.5b"]);
    assert.equal(byName["qwen2.5-1.5b"].discovered, false);

    // Cached result is reloaded offline with the discovered entries intact.
    const offline = JSON.parse((await runPythonAsync(["models", "--json", "--offline"], env)).stdout);
    assert.equal(offline.catalog.discovered, 3);
    assert.ok(offline.models.some((m) => m.name === "qwen3-5-4b" && m.discovered === true));

    // A 429 from the discovery host is non-fatal: curated catalog still served.
    treeStatus = 429;
    const throttled = JSON.parse((await runPythonAsync(["models", "--json", "--refresh"], env)).stdout);
    assert.equal(throttled.models.filter((m) => m.name.startsWith("qwen2.5")).length, 3);
    assert.ok(throttled.catalog.discovery_error.includes("429"));
  } finally {
    server.close();
    await cleanupDir(temp);
  }
});

test("r36: live models are classified into reasoning/chat/office/image/video and judged against local hardware", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-cats-"));
  const sha = (seed) => crypto.createHash("sha256").update(seed).digest("hex");
  const catalogModels = {
    "deepseek-ai/DeepSeek-R1-Distill-Qwen-1.5B-GGUF": {
      file: "DeepSeek-R1-Distill-Qwen-1.5B-Q4_K_M.gguf", size: 1100 * 1024 * 1024,
      pipeline: "text-generation", tags: ["gguf", "reasoning"],
    },
    "Qwen/Qwen3-Coder-4B-GGUF": {
      file: "Qwen3-Coder-4B-Q4_K_M.gguf", size: 2500 * 1024 * 1024,
      pipeline: "text-generation", tags: ["gguf", "code"],
    },
    "Qwen/Qwen3.5-2B-GGUF": {
      file: "Qwen3.5-2B-Q4_K_M.gguf", size: 1222 * 1024 * 1024,
      pipeline: "text-generation", tags: ["gguf", "conversational"],
    },
    "unsloth/FLUX.2-klein-4B-GGUF": {
      file: "FLUX.2-klein-4B-Q4_K_M.gguf", size: 2500 * 1024 * 1024,
      pipeline: "image-to-image", tags: ["gguf", "image-editing", "flux"],
    },
    "unsloth/Wan2.2-TI2V-5B-GGUF": {
      file: "Wan2.2-TI2V-5B-Q4_K_M.gguf", size: 3400 * 1024 * 1024,
      pipeline: "text-to-video", tags: ["gguf", "text-to-video"],
    },
  };
  const listingFor = (search) => {
    let repos;
    if (search === "flux") repos = ["unsloth/FLUX.2-klein-4B-GGUF"];
    else if (search === "wan2") repos = ["unsloth/Wan2.2-TI2V-5B-GGUF"];
    else repos = [
      "deepseek-ai/DeepSeek-R1-Distill-Qwen-1.5B-GGUF",
      "Qwen/Qwen3-Coder-4B-GGUF",
      "Qwen/Qwen3.5-2B-GGUF",
    ];
    return repos.map((repo) => ({
      modelId: repo, downloads: 1000, likes: 20,
      pipeline_tag: catalogModels[repo].pipeline, tags: catalogModels[repo].tags,
    }));
  };
  const server = http.createServer((req, res) => {
    const url = decodeURIComponent(req.url);
    if (url.startsWith("/api/models?")) {
      const search = new URL(url, "http://localhost").searchParams.get("search") || "";
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify(listingFor(search)));
      return;
    }
    const match = /^\/api\/models\/(.+)\/tree\/main/.exec(url);
    const info = match && catalogModels[match[1]];
    if (info) {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify([{ path: info.file, type: "file", size: info.size, lfs: { oid: sha(info.file) } }]));
      return;
    }
    res.writeHead(404);
    res.end();
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const common = {
    EZHOU_AI_CATALOG_URL: pathToFileURL(path.join(rootDir, "models/catalog.json")).href,
    EZHOU_AI_DISCOVERY_URL: [
      `${base}/api/models?search=flux&filter=gguf`,
      `${base}/api/models?search=wan2&filter=gguf`,
      `${base}/api/models?filter=gguf&sort=downloads`,
    ].join(","),
    XDG_CACHE_HOME: path.join(temp, "cache"),
    XDG_CONFIG_HOME: path.join(temp, "config"),
    XDG_DATA_HOME: path.join(temp, "data"),
  };
  try {
    const gpuEnv = {
      ...common,
      EZHOU_AI_HARDWARE_OVERRIDE: writeHardwareOverride(temp, {
        memory_mb: 12288, vram_mb: 8192, cores: 8,
        gpus: [{ name: "Test Radeon", vendor: "1002", device: "743f", source: "lspci", virtual: false }],
        vulkan: { installed: true, probe_ok: true, devices: ["Test Radeon (RADV)"], error: "" },
      }),
    };
    const report = JSON.parse((await runPythonAsync(["models", "--json", "--refresh"], gpuEnv)).stdout);
    const discovered = report.models.filter((m) => m.discovered);
    const byCat = Object.fromEntries(["reasoning", "chat", "office", "image", "video"].map((cat) => [cat, discovered.filter((m) => m.category === cat)]));
    for (const cat of Object.keys(byCat)) assert.ok(byCat[cat].length >= 1, `live discovered category ${cat}`);
    assert.equal(byCat.reasoning[0].category_label, "推理");
    assert.equal(byCat.image[0].category_label, "修图");
    assert.equal(byCat.video[0].category_label, "视频");
    for (const m of discovered.filter((m) => ["chat", "reasoning", "office"].includes(m.category))) {
      assert.equal(m.runnable, true, `${m.name} is runnable by llama.cpp`);
    }
    for (const m of discovered.filter((m) => ["image", "video"].includes(m.category))) {
      assert.equal(m.runnable, false, `${m.name} needs a dedicated engine`);
      assert.equal(m.recommendation.level, "recommended");
      assert.match(m.recommendation.label, /引擎待装/);
    }
    const curated = Object.fromEntries(report.models.filter((m) => !m.discovered).map((m) => [m.name, m]));
    assert.equal(curated["qwen2.5-0.5b"].category, "chat");
    assert.equal(curated["qwen2.5-1.5b"].category, "office");
    assert.equal(curated["qwen2.5-3b"].category, "reasoning");

    const cpuEnv = {
      ...common,
      EZHOU_AI_HARDWARE_OVERRIDE: writeHardwareOverride(temp, {
        memory_mb: 4096, vram_mb: 0, cores: 4,
        gpus: [{ name: "VirtualBox VMSVGA", virtual: true }],
        vulkan: { installed: true, probe_ok: false, devices: [], error: "" },
      }),
    };
    const cpuReport = JSON.parse((await runPythonAsync(["models", "--json", "--refresh"], cpuEnv)).stdout);
    const cpuImage = cpuReport.models.find((m) => m.discovered && m.category === "image");
    assert.ok(cpuImage, "a fitting image model is still listed on CPU-only hardware");
    assert.equal(cpuImage.recommendation.level, "not_recommended");
    assert.match(cpuImage.recommendation.label, /需独立显卡/);
    assert.equal(cpuImage.runnable, false);
  } finally {
    server.close();
    await cleanupDir(temp);
  }
});

test("r37: image engine detection, image model runnable flags and sd-cli command line", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-sd-"));
  const fakeCli = path.join(temp, "sd-cli");
  fs.writeFileSync(fakeCli, "stub");
  // minimal valid 1x1 PNG written by the fake sd-cli
  const png = Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/l9c7WQAAAABJRU5ErkJggg==",
    "base64",
  );
  const outPath = path.join(temp, "out.png");
  const code = [
    "mod._bootstrap_catalog()",
    "import json, os, pathlib, subprocess, types",
    "captured = {}",
    "def fake_run(cmd, **kw):",
    "    captured['cmd'] = cmd",
    "    captured['env_ld'] = kw.get('env', {}).get('LD_LIBRARY_PATH', '')",
    "    out = cmd[cmd.index('-o') + 1]",
    "    pathlib.Path(out).write_bytes(bytes.fromhex(" + JSON.stringify(png.toString("hex")) + "))",
    "    return types.SimpleNamespace(returncode=0)",
    "mod.subprocess.run = fake_run",
    "res = mod.generate_image('a red apple', {}, width=256, height=256, steps=4, seed=7, negative='blurry', output=" + JSON.stringify(outPath) + ")",
    "print(json.dumps({'res': res, 'cmd': captured.get('cmd'), 'ld': captured.get('env_ld')}))",
  ].join("\n");
  try {
    const env = {
      EZHOU_AI_SD_CLI: fakeCli,
      EZHOU_AI_MODEL_CATALOG_FILE: path.join(rootDir, "models/catalog.json"),
      EZHOU_AI_CATALOG_URL: pathToFileURL(path.join(rootDir, "models/catalog.json")).href,
      EZHOU_AI_DISCOVERY_URL: "off",
      XDG_DATA_HOME: path.join(temp, "data"),
      XDG_CACHE_HOME: path.join(temp, "cache"),
      XDG_CONFIG_HOME: path.join(temp, "config"),
      PYTHONUTF8: "1",
    };
    // engine detection
    const engine = importModule("print(json.dumps(mod.detect_image_engine({'accelerated': False})))", env);
    assert.equal(engine.installed, true);
    assert.equal(engine.backend, "cpu");
    assert.equal(engine.cli, fakeCli);
    // put a fake installed image model in place
    const modelsDir = path.join(temp, "data", "ezhou-ai", "models");
    fs.mkdirSync(modelsDir, { recursive: true });
    const catalog = JSON.parse(fs.readFileSync(path.join(rootDir, "models/catalog.json"), "utf8"));
    const sd = catalog.models["sd15-q4-0"];
    fs.writeFileSync(path.join(modelsDir, sd.file), Buffer.alloc(0));
    // full generate_image with monkeypatched subprocess.run
    const result = importModule(code, env);
    assert.equal(result.res.ok, true, JSON.stringify(result.res));
    assert.equal(result.res.width, 256);
    assert.equal(result.res.steps, 4);
    assert.equal(result.res.backend, "cpu");
    const cmd = result.cmd;
    assert.equal(cmd[0], fakeCli);
    assert.ok(cmd.includes("-M") && cmd.includes("img_gen"));
    assert.equal(cmd[cmd.indexOf("-p") + 1], "a red apple");
    assert.equal(cmd[cmd.indexOf("--steps") + 1], "4");
    assert.equal(cmd[cmd.indexOf("-W") + 1], "256");
    assert.equal(cmd[cmd.indexOf("-H") + 1], "256");
    assert.equal(cmd[cmd.indexOf("--seed") + 1], "7");
    assert.equal(cmd[cmd.indexOf("-n") + 1], "blurry");
    assert.ok(cmd.includes("-o") && cmd.includes(outPath));
    assert.match(result.ld, new RegExp(temp.replace(/\\/g, "\\\\")));

    // No engine: generate_image returns a clear error instead of crashing.
    const noEngine = importModule(
      "print(json.dumps(mod.generate_image('x', {}, output='C:/nonexistent/x.png')))",
      { ...env, EZHOU_AI_SD_CLI: "" },
    );
    assert.equal(noEngine.ok, false);
    assert.match(noEngine.error, /未安装图像引擎/);

    // No image model downloaded: clear error.
    fs.rmSync(modelsDir, { recursive: true, force: true });
    const noModel = importModule(
      "print(json.dumps(mod.generate_image('x', {}, output='C:/nonexistent/x.png')))",
      env,
    );
    assert.equal(noModel.ok, false);
    assert.match(noModel.error, /尚未下载图像模型|尚未下载/);
  } finally {
    await cleanupDir(temp);
  }
});

test("r37: models --json marks image models runnable only with the engine and gives CPU advice", { skip }, async () => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-sd2-"));
  try {
    const fakeCli = path.join(temp, "sd-cli");
    fs.writeFileSync(fakeCli, "stub");
    const hw = writeHardwareOverride(temp, {
      memory_mb: 8192, vram_mb: 0, cores: 4,
      gpus: [{ name: "VirtualBox VMSVGA", virtual: true }],
      vulkan: { installed: true, probe_ok: false, devices: [], error: "" },
    });
    const env = {
      EZHOU_AI_SD_CLI: fakeCli,
      EZHOU_AI_HARDWARE_OVERRIDE: hw,
      EZHOU_AI_CATALOG_URL: pathToFileURL(path.join(rootDir, "models/catalog.json")).href,
      EZHOU_AI_DISCOVERY_URL: "off",
      XDG_DATA_HOME: path.join(temp, "data"),
      XDG_CACHE_HOME: path.join(temp, "cache"),
      XDG_CONFIG_HOME: path.join(temp, "config"),
    };
    let report = JSON.parse((await runPythonAsync(["models", "--json", "--refresh"], env)).stdout);
    assert.equal(report.image_engine.installed, true);
    assert.equal(report.image_engine.backend, "cpu");
    const imageModels = report.models.filter((m) => m.category === "image");
    assert.ok(imageModels.length >= 2);
    for (const model of imageModels) {
      assert.equal(model.runnable, true, "image models runnable when the engine is installed");
      assert.match(model.recommendation.label, /CPU 较慢|推荐/);
    }
    const videoModels = report.models.filter((m) => m.category === "video");
    for (const model of videoModels) {
      assert.equal(model.runnable, false, "video generation is not wired yet");
    }
    // without the engine override: image models are not runnable
    report = JSON.parse((await runPythonAsync(["models", "--json", "--offline"], { ...env, EZHOU_AI_SD_CLI: "" })).stdout);
    for (const model of report.models.filter((m) => m.category === "image")) {
      assert.equal(model.runnable, false);
      assert.equal(model.recommendation.level, "not_recommended");
    }
  } finally {
    await cleanupDir(temp);
  }
});
