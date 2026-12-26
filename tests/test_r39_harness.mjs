// Regression checks for the r39 Harness2-style local evaluation/optimization
// foundation: telemetry, reports, benchmark history, guarded config tuning
// with rollback, adaptive prompt hints and declarative user skills.
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const script = path.join(rootDir, "overlay/includes.chroot/usr/local/bin/ezhou-ai");
const python = process.env.PYTHON || (process.platform === "win32" ? "python" : "python3");
const pythonReady = spawnSync(python, ["--version"], { encoding: "utf8" }).status === 0;
const skip = !pythonReady;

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

function tempEnv(temp) {
  const hw = path.join(temp, "hw.json");
  fs.writeFileSync(
    hw,
    JSON.stringify({
      memory_mb: 4096,
      vram_mb: 0,
      cores: 4,
      gpus: [{ name: "VirtualBox VMSVGA", virtual: true }],
      vulkan: { installed: true, probe_ok: false, devices: [], error: "" },
    }),
  );
  const catalog = path.join(temp, "catalog.json");
  fs.writeFileSync(
    catalog,
    JSON.stringify({
      schema: 1,
      version: "test-r39",
      models: {
        fake: {
          label: "fake",
          file: "fake.gguf",
          repo: "test/fake",
          size: 4,
          sha256: "0".repeat(64),
        },
      },
    }),
  );
  return {
    EZHOU_AI_MODEL_CATALOG_FILE: catalog,
    EZHOU_AI_DISCOVERY_URL: "off",
    EZHOU_AI_HARDWARE_OVERRIDE: hw,
    XDG_CACHE_HOME: path.join(temp, "cache"),
    XDG_CONFIG_HOME: path.join(temp, "config"),
    XDG_DATA_HOME: path.join(temp, "data"),
  };
}

test("r39: harness CLI, benchmark history, guarded optimize and rollback are wired", () => {
  const source = fs.readFileSync(script, "utf8");
  for (const token of [
    "def _harness_trace_start",
    "def _harness_metrics",
    "def _benchmark_thread_plan",
    "def _harness_optimize",
    "def _harness_tune",
    "def _harness_doctor",
    "def _cmd_harness",
    "save_skill",
    "_harness_adaptive_context",
    "_harness_skills_context",
    "_snapshot_config",
    "_restore_last_config",
  ]) {
    assert.ok(source.includes(token), `ezhou-ai missing ${token}`);
  }
  assert.match(source, /harness_parser = sub\.add_parser\("harness"/);
  assert.match(source, /args\.command == "harness"/);
  const doc = fs.readFileSync(path.join(rootDir, "docs/r39-harness-upgrade.md"), "utf8");
  assert.match(doc, /Harness2/);
});

test(
  "r39: telemetry, adaptive prompt and declarative skills work locally",
  { skip },
  () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-harness-"));
    try {
      const env = tempEnv(temp);
      const code = [
        "mod._bootstrap_catalog()",
        "config = mod._load_config()",
        "config['model'] = 'fake'",
        "for i in range(6):",
        "    t = mod._harness_trace_start('cli', config, 'hello')",
        "    mod._harness_trace_tool(t, 'run_shell', '{}', '错误：test failure', 12.5)",
        "    mod._harness_trace_finish(t, i < 3, 'boom' if i >= 3 else '')",
        "metrics = mod._harness_metrics()",
        "hint = mod._harness_adaptive_context(config)",
        "mod._harness_skill_save('weekly', '周报流程', '先列部门数据再生成电子表格')",
        "skills_context = mod._harness_skills_context(config)",
        "print(json.dumps({'metrics': metrics, 'hint': hint, 'skills': skills_context}))",
      ].join("\n");
      const output = importModule(code, env);
      assert.equal(output.metrics.runs, 6);
      assert.equal(output.metrics.completed, 3);
      assert.equal(output.metrics.tool_failed, 6);
      assert.match(output.hint, /历史评估提示/);
      assert.match(output.hint, /run_shell/);
      assert.match(output.skills, /weekly/);
      assert.match(output.skills, /先列部门数据/);
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "r39: optimize applies benchmark-backed threads with snapshot and rollback",
  { skip },
  () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-harness-opt-"));
    try {
      const env = tempEnv(temp);
      const configDir = path.join(temp, "config", "ezhou-ai");
      fs.mkdirSync(configDir, { recursive: true });
      fs.writeFileSync(
        path.join(configDir, "config.json"),
        JSON.stringify({ model: "fake", threads: 1, harness_auto_optimize: true }),
      );
      const harnessDir = path.join(temp, "data", "ezhou-ai", "harness");
      fs.mkdirSync(harnessDir, { recursive: true });
      const rows = [];
      for (let i = 0; i < 3; i++) {
        rows.push(
          JSON.stringify({
            ts: i, model: "fake", backend: "cpu", threads: 1,
            tokens_per_second: 10, first_token_ms: 100, total_ms: 1000,
            completion_tokens: 48, context_size: 4096,
          }),
        );
      }
      for (let i = 0; i < 3; i++) {
        rows.push(
          JSON.stringify({
            ts: i + 10, model: "fake", backend: "cpu", threads: 4,
            tokens_per_second: 16, first_token_ms: 90, total_ms: 800,
            completion_tokens: 48, context_size: 4096,
          }),
        );
      }
      fs.writeFileSync(path.join(harnessDir, "benchmarks.jsonl"), rows.join("\n") + "\n");

      let result = runPython(
        ["harness", "skills", "add", "weekly", "先列部门数据再生成电子表格"],
        env,
      );
      assert.equal(result.status, 0, result.stderr);
      const listed = runPython(["harness", "skills", "list", "--json"], env);
      assert.equal(JSON.parse(listed.stdout).skills[0].name, "weekly");

      result = runPython(["harness", "report", "--json"], env);
      assert.equal(result.status, 0, result.stderr);
      const report = JSON.parse(result.stdout);
      assert.equal(report.optimization.available, true);
      assert.equal(report.optimization.suggested_threads, 4);

      result = runPython(["harness", "optimize", "--apply", "--json"], env);
      assert.equal(result.status, 0, result.stderr);
      const applied = JSON.parse(result.stdout);
      assert.equal(applied.applied, true);
      assert.equal(applied.changes.threads[1], 4);
      const saved = JSON.parse(
        fs.readFileSync(path.join(configDir, "config.json"), "utf8"),
      );
      assert.equal(saved.threads, 4);

      const history = runPython(["harness", "history", "--json"], env);
      assert.equal(JSON.parse(history.stdout).length, 1);

      result = runPython(["harness", "rollback", "--json"], env);
      assert.equal(result.status, 0, result.stderr);
      const restored = JSON.parse(
        fs.readFileSync(path.join(configDir, "config.json"), "utf8"),
      );
      assert.equal(restored.threads, 1);

      result = runPython(["harness", "doctor", "--json"], env);
      assert.equal(result.status, 0, result.stderr);
      const doctor = JSON.parse(result.stdout);
      assert.ok(Array.isArray(doctor.checks) && doctor.checks.length >= 6);
      assert.ok(doctor.checks.some((item) => item.name === "config"));
      assert.ok(doctor.checks.some((item) => item.name === "telemetry"));
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "r39: benchmark command records local benchmark history for later self-optimization",
  { skip },
  async () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-harness-bench-"));
    const server = http.createServer((req, res) => {
      if (req.url === "/health") {
        res.writeHead(200, { "content-type": "application/json" });
        res.end('{"status":"ok"}');
        return;
      }
      if (req.url === "/v1/chat/completions") {
        req.resume();
        req.on("end", () => {
          res.writeHead(200, { "content-type": "application/json" });
          res.end(
            JSON.stringify({
              choices: [{ message: { role: "assistant", content: "完成。" } }],
              usage: { prompt_tokens: 8, completion_tokens: 8 },
            }),
          );
        });
        return;
      }
      res.writeHead(404);
      res.end();
    });
    await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
    try {
      const env = {
        ...tempEnv(temp),
        EZHOU_AI_SERVER_URL: `http://127.0.0.1:${server.address().port}`,
      };
      const configDir = path.join(temp, "config", "ezhou-ai");
      fs.mkdirSync(configDir, { recursive: true });
      fs.writeFileSync(
        path.join(configDir, "config.json"),
        JSON.stringify({ model: "fake", threads: 2 }),
      );
      const result = await runPythonAsync(["benchmark", "--json", "--max-tokens", "8"], env);
      assert.equal(result.status, 0, result.stderr);
      const payload = JSON.parse(result.stdout);
      assert.ok(payload.tokens_per_second > 0);
      assert.equal(payload.threads, 2);
      const benchPath = path.join(temp, "data", "ezhou-ai", "harness", "benchmarks.jsonl");
      assert.ok(fs.existsSync(benchPath), "benchmark result must be persisted locally");
      const lines = fs.readFileSync(benchPath, "utf8").trim().split(/\r?\n/);
      assert.equal(lines.length, 1);
      const entry = JSON.parse(lines[0]);
      assert.equal(entry.model, "fake");
      assert.equal(entry.threads, 2);
      assert.ok(entry.tokens_per_second > 0);
    } finally {
      server.close();
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);
