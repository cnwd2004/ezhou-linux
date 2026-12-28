import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import readline from "node:readline";
import { fileURLToPath, pathToFileURL } from "node:url";
import test from "node:test";

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const script = path.join(
  rootDir,
  "overlay/includes.chroot/usr/local/bin/ezhou-ai",
);
const python =
  process.env.PYTHON || (process.platform === "win32" ? "python" : "python3");
const skip = process.platform === "win32";
const hasOpenpyxl =
  !skip &&
  spawnSync(python, ["-c", "import openpyxl"], { encoding: "utf8" }).status ===
    0;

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

function startFakeOpenAI(responder) {
  const requests = [];
  const server = http.createServer((req, res) => {
    if (req.method === "GET" && req.url === "/health") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end('{"status":"ok"}');
      return;
    }
    if (req.method === "POST" && req.url === "/v1/chat/completions") {
      const chunks = [];
      req.on("data", (chunk) => chunks.push(chunk));
      req.on("end", () => {
        const body = JSON.parse(Buffer.concat(chunks).toString("utf8"));
        requests.push(body);
        const message = responder(body, requests.length);
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify({ choices: [{ message }] }));
      });
      return;
    }
    res.writeHead(404);
    res.end();
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      resolve({ server, port: server.address().port, requests });
    });
  });
}

function defaultResponder(body) {
  const hasToolResult = (body.messages || []).some(
    (message) => message.role === "tool",
  );
  return hasToolResult
    ? { role: "assistant", content: "本地 AI 测试完成" }
    : {
        role: "assistant",
        content: "",
        tool_calls: [
          {
            id: "call_1",
            type: "function",
            function: {
              name: "run_shell",
              arguments: JSON.stringify({ command: "printf ezhou-ai-ok" }),
            },
          },
        ],
      };
}

// A tiny OpenAI-compatible SSE server used to verify the GUI bridge streams
// tokens while the model is still generating.
function startFakeSseOpenAI() {
  const requests = [];
  const server = http.createServer((req, res) => {
    if (req.method === "GET" && req.url === "/health") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end('{"status":"ok"}');
      return;
    }
    if (req.method === "POST" && req.url === "/v1/chat/completions") {
      const chunks = [];
      req.on("data", (chunk) => chunks.push(chunk));
      req.on("end", () => {
        const body = JSON.parse(Buffer.concat(chunks).toString("utf8"));
        requests.push(body);
        if (!body.stream) {
          res.writeHead(200, { "content-type": "application/json" });
          res.end(
            JSON.stringify({
              choices: [{ message: { role: "assistant", content: "非流式回复" } }],
            }),
          );
          return;
        }
        res.writeHead(200, { "content-type": "text/event-stream" });
        let index = 0;
        const parts = ["你好，", "这是流式", "回复。"];
        const tick = () => {
          if (index < parts.length) {
            res.write(
              "data: " +
                JSON.stringify({
                  choices: [{ delta: { content: parts[index] } }],
                }) +
                "\n\n",
            );
            index += 1;
            setTimeout(tick, 120);
          } else {
            res.end("data: [DONE]\n\n");
          }
        };
        tick();
      });
      return;
    }
    res.writeHead(404);
    res.end();
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      resolve({ server, port: server.address().port, requests });
    });
  });
}

test("local AI model catalog exposes downloadable models", { skip }, () => {
  // r35: the catalog comes from a remote document; tests serve the repo copy
  // through a file:// URL so they stay deterministic and offline-friendly.
  const catalogUrl = pathToFileURL(path.join(rootDir, "models/catalog.json")).href;
  const result = runPython(["models"], {
    EZHOU_AI_CATALOG_URL: catalogUrl,
    EZHOU_AI_DISCOVERY_URL: "off",
    XDG_CACHE_HOME: fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-cat-")),
  });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /qwen2\.5-1\.5b/);
  assert.match(result.stdout, /qwen2\.5-3b/);
  assert.match(result.stdout, /模型目录 2026\.12\.28-r40/);
});

test(
  "local AI agent executes a shell tool call and records local habits",
  { skip },
  async () => {
    const { server, port, requests } = await startFakeOpenAI(defaultResponder);
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-ai-"));
    try {
      const dataHome = path.join(temp, "data");
      const cacheHome = path.join(temp, "cache");
      const env = {
        EZHOU_AI_SERVER_URL: `http://127.0.0.1:${port}`,
        EZHOU_AI_CONFIG: path.join(temp, "config.json"),
        XDG_DATA_HOME: dataHome,
        XDG_CACHE_HOME: cacheHome,
      };
      const result = await runPythonAsync(
        ["ask", "--auto-approve", "运行测试命令"],
        env,
      );
      assert.equal(result.status, 0, result.stderr);
      assert.match(result.stdout, /本地 AI 测试完成/);
      assert.match(result.stderr, /ezhou-ai-ok/);
      assert.equal(requests.length, 2);
      for (const request of requests) {
        assert.ok(
          request.repeat_penalty > 1.0,
          "r45: chat requests must enable repetition penalties",
        );
        assert.ok(request.repeat_last_n >= 64);
        assert.ok(request.presence_penalty > 0);
        assert.ok(request.frequency_penalty > 0);
        assert.ok(request.dry_multiplier > 0, "r45: DRY must be active");
        assert.ok(
          request.temperature >= 0.5,
          "r45: avoid the near-greedy temperature that locks small models into loops",
        );
      }
      const toolResult = requests[1].messages.find(
        (message) => message.role === "tool",
      );
      assert.ok(toolResult, "the tool result must be returned to the model");
      assert.match(toolResult.content, /ezhou-ai-ok/);
      const profile = JSON.parse(
        fs.readFileSync(
          path.join(dataHome, "ezhou-ai", "profile.json"),
          "utf8",
        ),
      );
      assert.equal(profile.runs, 1);
      assert.equal(profile.tools.run_shell.count, 1);
      const habits = runPython(["habits"], env);
      assert.equal(habits.status, 0, habits.stderr);
      assert.match(habits.stdout, /run_shell/);
    } finally {
      server.close();
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "local AI creates and reads an Excel spreadsheet with approval",
  { skip: skip || !hasOpenpyxl },
  async () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-ai-office-"));
    const spreadsheet = path.join(temp, "report.xlsx");
    const { server, port, requests } = await startFakeOpenAI(
      (body, count) => {
        if (count === 1) {
          return {
            role: "assistant",
            content: "",
            tool_calls: [
              {
                id: "call_create",
                type: "function",
                function: {
                  name: "spreadsheet_create",
                  arguments: JSON.stringify({
                    path: spreadsheet,
                    rows: [
                      ["姓名", "部门"],
                      ["张三", "办公室"],
                    ],
                  }),
                },
              },
            ],
          };
        }
        if (count === 2) {
          return {
            role: "assistant",
            content: "",
            tool_calls: [
              {
                id: "call_read",
                type: "function",
                function: {
                  name: "spreadsheet_read",
                  arguments: JSON.stringify({ path: spreadsheet }),
                },
              },
            ],
          };
        }
        return { role: "assistant", content: "表格已生成并核对" };
      },
    );
    try {
      const result = await runPythonAsync(
        ["ask", "--auto-approve", "生成一个包含姓名和部门的表格"],
        {
          EZHOU_AI_SERVER_URL: `http://127.0.0.1:${port}`,
          EZHOU_AI_CONFIG: path.join(temp, "config.json"),
          XDG_DATA_HOME: path.join(temp, "data"),
          XDG_CACHE_HOME: path.join(temp, "cache"),
        },
      );
      assert.equal(result.status, 0, result.stderr);
      assert.match(result.stdout, /表格已生成并核对/);
      assert.ok(fs.existsSync(spreadsheet), "the xlsx file must be created");
      assert.equal(requests.length, 3);
      const finalTool = requests[2].messages.filter(
        (message) => message.role === "tool",
      );
      assert.equal(finalTool.length, 2);
      assert.match(finalTool[1].content, /张三/);
    } finally {
      server.close();
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "local AI remembers an explicit long-term preference",
  { skip },
  async () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-ai-pref-"));
    const { server, port, requests } = await startFakeOpenAI((_body, count) => {
      if (count === 1) {
        return {
          role: "assistant",
          content: "",
          tool_calls: [
            {
              id: "call_pref",
              type: "function",
              function: {
                name: "save_preference",
                arguments: JSON.stringify({
                  key: "周报格式",
                  value: "表格第一列固定为部门",
                }),
              },
            },
          ],
        };
      }
      return { role: "assistant", content: "已记住你的周报格式" };
    });
    try {
      const dataHome = path.join(temp, "data");
      const result = await runPythonAsync(
        ["ask", "--auto-approve", "以后周报都按这个格式"],
        {
          EZHOU_AI_SERVER_URL: `http://127.0.0.1:${port}`,
          EZHOU_AI_CONFIG: path.join(temp, "config.json"),
          XDG_DATA_HOME: dataHome,
          XDG_CACHE_HOME: path.join(temp, "cache"),
        },
      );
      assert.equal(result.status, 0, result.stderr);
      assert.match(result.stdout, /已记住你的周报格式/);
      assert.equal(requests.length, 2);
      const profile = JSON.parse(
        fs.readFileSync(
          path.join(dataHome, "ezhou-ai", "profile.json"),
          "utf8",
        ),
      );
      assert.equal(
        profile.preferences["周报格式"].value,
        "表格第一列固定为部门",
      );
    } finally {
      server.close();
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "GUI bridge requests confirmation and completes a turn",
  { skip },
  async () => {
    const { server, port } = await startFakeOpenAI(defaultResponder);
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-ai-gui-"));
    const child = spawn(python, [script, "gui-bridge"], {
      cwd: rootDir,
      env: {
        ...process.env,
        PYTHONUTF8: "1",
        EZHOU_AI_SERVER_URL: `http://127.0.0.1:${port}`,
        EZHOU_AI_CONFIG: path.join(temp, "config.json"),
        XDG_DATA_HOME: path.join(temp, "data"),
        XDG_CACHE_HOME: path.join(temp, "cache"),
      },
      stdio: ["pipe", "pipe", "ignore"],
    });
    const events = [];
    const lines = readline.createInterface({ input: child.stdout });
    lines.on("line", (line) => {
      try {
        events.push(JSON.parse(line));
      } catch {
        // A non-JSON line would indicate the bridge leaked human output.
        events.push({ type: "invalid-json", line });
      }
    });
    const waitFor = (predicate, timeout = 15000) =>
      new Promise((resolve, reject) => {
        const start = Date.now();
        const tick = () => {
          const found = events.find(predicate);
          if (found) {
            resolve(found);
            return;
          }
          if (Date.now() - start > timeout) {
            reject(
              new Error(`timed out; events=${JSON.stringify(events)}`),
            );
            return;
          }
          setTimeout(tick, 50);
        };
        tick();
      });
    try {
      await waitFor((event) => event.type === "ready");
      child.stdin.write(
        JSON.stringify({ type: "user", text: "执行桥接测试" }) + "\n",
      );
      const confirm = await waitFor((event) => event.type === "confirm");
      assert.equal(confirm.name, "run_shell");
      child.stdin.write(
        JSON.stringify({
          type: "confirm",
          id: confirm.id,
          approved: true,
        }) + "\n",
      );
      const assistant = await waitFor((event) => event.type === "assistant");
      const turnEnd = await waitFor((event) => event.type === "turn_end");
      const toolResult = await waitFor((event) => event.type === "tool_result");
      assert.equal(assistant.content, "本地 AI 测试完成");
      assert.equal(turnEnd.ok, true);
      assert.match(toolResult.content, /ezhou-ai-ok/);
      assert.ok(events.every((event) => event.type !== "invalid-json"));
    } finally {
      lines.close();
      child.kill();
      server.close();
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "GUI bridge streams answer deltas over SSE and falls back to JSON replies",
  { skip },
  async () => {
    const { server, port, requests } = await startFakeSseOpenAI();
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-ai-sse-"));
    const startBridge = () => {
      const child = spawn(python, [script, "gui-bridge"], {
        cwd: rootDir,
        env: {
          ...process.env,
          PYTHONUTF8: "1",
          EZHOU_AI_SERVER_URL: `http://127.0.0.1:${port}`,
          EZHOU_AI_CONFIG: path.join(temp, "config.json"),
          XDG_DATA_HOME: path.join(temp, "data"),
          XDG_CACHE_HOME: path.join(temp, "cache"),
        },
        stdio: ["pipe", "pipe", "ignore"],
      });
      const events = [];
      const lines = readline.createInterface({ input: child.stdout });
      lines.on("line", (line) => {
        try {
          events.push(JSON.parse(line));
        } catch {
          events.push({ type: "invalid-json", line });
        }
      });
      return { child, events, lines };
    };
    const waitFor = (events, predicate, timeout = 15000) =>
      new Promise((resolve, reject) => {
        const start = Date.now();
        const tick = () => {
          const found = events.find(predicate);
          if (found) return resolve(found);
          if (Date.now() - start > timeout) {
            return reject(
              new Error(`timed out; events=${JSON.stringify(events)}`),
            );
          }
          setTimeout(tick, 50);
        };
        tick();
      });
    const bridge = startBridge();
    try {
      await waitFor(bridge.events, (event) => event.type === "ready");
      bridge.child.stdin.write(
        JSON.stringify({ type: "user", text: "流式回答测试" }) + "\n",
      );
      await waitFor(bridge.events, (event) => event.type === "turn_end");
      const partials = bridge.events.filter(
        (event) => event.type === "assistant_partial",
      );
      assert.ok(partials.length >= 3, "each SSE chunk produces a delta event");
      assert.ok(partials.some((event) => typeof event.delta === "string"));
      assert.equal(
        partials.map((event) => event.delta).join(""),
        "你好，这是流式回复。",
      );
      const assistant = bridge.events.find(
        (event) => event.type === "assistant",
      );
      assert.equal(assistant.content, "你好，这是流式回复。");
      assert.equal(
        bridge.events.find((event) => event.type === "turn_end").ok,
        true,
      );
      assert.ok(bridge.events.every((event) => event.type !== "invalid-json"));
      assert.ok(
        bridge.events.findIndex((event) => event.type === "assistant_partial") <
          bridge.events.findIndex((event) => event.type === "assistant"),
        "deltas arrive before the final assistant message",
      );
      assert.equal(
        bridge.events.find((event) => event.type === "turn_start") !== undefined,
        true,
      );
      assert.equal(requests[0].stream, true, "bridge asks the server to stream");
      assert.ok(
        requests[0].repeat_penalty > 1.0,
        "r45: streamed chat requests must also enable repetition penalties",
      );
      assert.ok(requests[0].dry_multiplier > 0);
      assert.ok(requests[0].temperature >= 0.5);
      bridge.child.stdin.end();
      bridge.child.kill();
      bridge.lines.close();

      // Non-streaming JSON response must still be accepted.
      const original = server.listeners("request")[0];
      server.removeAllListeners("request");
      server.on("request", (req, res) => {
        if (req.method === "POST") {
          req.resume();
          req.on("end", () => {
            res.writeHead(200, { "content-type": "application/json" });
            res.end(
              JSON.stringify({
                choices: [{ message: { role: "assistant", content: "非流式回复" } }],
              }),
            );
          });
          return;
        }
        original(req, res);
      });
      const fallback = startBridge();
      await waitFor(fallback.events, (event) => event.type === "ready");
      fallback.child.stdin.write(
        JSON.stringify({ type: "user", text: "回退测试" }) + "\n",
      );
      await waitFor(fallback.events, (event) => event.type === "turn_end");
      assert.equal(
        fallback.events.find((event) => event.type === "assistant").content,
        "非流式回复",
      );
      fallback.child.stdin.end();
      fallback.child.kill();
      fallback.lines.close();
    } finally {
      bridge.child.kill();
      bridge.lines.close();
      server.close();
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);

test(
  "r47: long conversations are compacted below the context limit and remembered",
  { skip },
  () => {
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-ai-compact-"));
    try {
      const probe = path.join(temp, "probe.py");
      fs.writeFileSync(
        probe,
        [
          "import importlib.util, json, os, sys",
          "from importlib.machinery import SourceFileLoader",
          `loader = SourceFileLoader("ezhou_ai_backend", ${JSON.stringify(script)})`,
          "spec = importlib.util.spec_from_loader('ezhou_ai_backend', loader)",
          "mod = importlib.util.module_from_spec(spec)",
          "spec.loader.exec_module(mod)",
          "config = {'context_size': 4096, 'max_tokens': 512, 'model': 'test'}",
          "messages = [{'role': 'system', 'content': '你是助手，请遵守规则。'}]",
          "for i in range(30):",
          "    messages.append({'role': 'user', 'content': ('第%d个问题 ' % i) + ('详细描述' * 70)})",
          "    messages.append({'role': 'assistant', 'content': ('第%d个回答 ' % i) + ('结论内容' * 70)})",
          "messages.append({'role': 'user', 'content': '现在请继续回答'})",
          "state = {'summary': '', 'system_prompt': messages[0]['content']}",
          "before = mod._messages_tokens(messages)",
          "budget = mod._prompt_budget(config)",
          "mod._compact_context('http://127.0.0.1:1', config, messages, state)",
          "after = mod._messages_tokens(messages)",
          "profile = json.loads((mod._data_home() / 'ezhou-ai/profile.json').read_text(encoding='utf-8'))",
          "kinds = [item.get('kind') for item in profile.get('memories', [])]",
          "print(json.dumps({'before': before, 'after': after, 'budget': budget, 'count': len(messages), 'summary': state['summary'], 'system_has_summary': '此前对话摘要' in messages[0]['content'], 'remembered': 'conversation_summary' in kinds}, ensure_ascii=False))",
        ].join("\n"),
      );
      const result = spawnSync(python, [probe], {
        encoding: "utf8",
        env: {
          ...process.env,
          PYTHONUTF8: "1",
          XDG_DATA_HOME: path.join(temp, "data"),
          XDG_CACHE_HOME: path.join(temp, "cache"),
          EZHOU_AI_CONFIG: path.join(temp, "config.json"),
          EZHOU_AI_DISCOVERY_URL: "off",
        },
      });
      assert.equal(result.status, 0, result.stderr);
      const report = JSON.parse(result.stdout.trim().split(/\r?\n/).pop());
      assert.ok(report.before > report.budget, "test fixture must exceed the context budget");
      assert.ok(report.after <= report.budget, "compaction must bring the request below budget");
      assert.ok(report.count < 63, "old turns must be removed from the model-facing context");
      assert.ok(report.summary.length > 0, "a rolling summary must be produced");
      assert.equal(report.system_has_summary, true);
      assert.equal(report.remembered, true, "summary must be stored in long-term memory");
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);
