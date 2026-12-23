import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";

const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const script = path.join(
  rootDir,
  "overlay/includes.chroot/usr/local/bin/ezhou-ai",
);
const python =
  process.env.PYTHON || (process.platform === "win32" ? "python" : "python3");
const skip = process.platform === "win32";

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

function startFakeOpenAI() {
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
        const hasToolResult = (body.messages || []).some(
          (message) => message.role === "tool",
        );
        const message = hasToolResult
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

test(
  "local AI model catalog exposes downloadable models",
  { skip },
  () => {
    const result = runPython(["models"]);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /qwen2\.5-1\.5b/);
    assert.match(result.stdout, /qwen2\.5-3b/);
  },
);

test(
  "local AI agent executes a shell tool call and returns the final answer",
  { skip },
  async () => {
    const { server, port, requests } = await startFakeOpenAI();
    const temp = fs.mkdtempSync(path.join(os.tmpdir(), "ezhou-ai-"));
    try {
      const result = await runPythonAsync(
        ["ask", "--auto-approve", "运行测试命令"],
        {
          EZHOU_AI_SERVER_URL: `http://127.0.0.1:${port}`,
          EZHOU_AI_CONFIG: path.join(temp, "config.json"),
        },
      );
      assert.equal(result.status, 0, result.stderr);
      assert.match(result.stdout, /本地 AI 测试完成/);
      assert.match(result.stderr, /ezhou-ai-ok/);
      assert.equal(requests.length, 2);
      const toolResult = requests[1].messages.find(
        (message) => message.role === "tool",
      );
      assert.ok(toolResult, "the tool result must be returned to the model");
      assert.match(toolResult.content, /ezhou-ai-ok/);
    } finally {
      server.close();
      fs.rmSync(temp, { recursive: true, force: true });
    }
  },
);
