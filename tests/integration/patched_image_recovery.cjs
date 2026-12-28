#!/usr/bin/env node
// TEST-024: opt-in real CPA image against a synthetic loopback upstream only.
"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const http = require("node:http");
const { randomUUID } = require("node:crypto");
const { execFileSync } = require("node:child_process");
const { setTimeout: wait } = require("node:timers/promises");

async function main() {
  const [image, out, retry = "0", mode] = process.argv.slice(2);
  assert.match(image || "", /@sha256:[a-f0-9]{64}$/);
  assert.ok(retry === "0" || retry === "3", "bounded retry qualification: 0 or 3");
  const requestRetry = Number(retry);
  const admission = mode === "--admission";
  assert.ok(!mode || admission);
  assert.ok(out && !fs.existsSync(out), "fresh output path required");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "cpa-recovery-fixture-"));
  const name = `cpa-recovery-fixture-${randomUUID()}`;
  const results = { test: "TEST-024", image, requestRetry, syntheticUpstream: true, startedAt: new Date().toISOString(), upstreamCalls: 0, responses: [] };
  if (admission) results.codexStarts = 0;
  const upstream = http.createServer((req, res) => {
    req.resume();
    if (admission && req.method === "POST" && req.url === "/responses" &&
        req.headers.authorization === "Bearer synthetic-codex") {
      results.codexStarts++;
      res.writeHead(200, { "Content-Type": "text/event-stream" });
      const completed = { type: "response.completed", response: {
        id: "resp_fixture", object: "response", model: "gpt-6-luna", status: "completed", output: [],
        usage: { input_tokens: 1, output_tokens: 1, total_tokens: 2 },
      } };
      res.end(`event: response.completed
data: ${JSON.stringify(completed)}

`);
      return;
    }
    // Local health probes must never consume the first simulated failure.
    if (req.method !== "POST" || req.url !== "/v1/chat/completions") {
      res.writeHead(404).end();
      return;
    }
    if (req.headers.authorization !== "Bearer synthetic-upstream") {
      res.writeHead(401).end();
      return;
    }
    results.upstreamCalls += 1;
    res.setHeader("Content-Type", "application/json");
    res.setHeader("X-Synthetic-Private", "must-not-pass-through");
    if (results.upstreamCalls === 1) {
      res.writeHead(503);
      res.end(JSON.stringify({ error: { message: "synthetic upstream unavailable", type: "server_error" } }));
    } else {
      res.end(JSON.stringify({ id: "synthetic", object: "chat.completion", model: "recovery-probe", choices: [{ index: 0, message: { role: "assistant", content: "RECOVERED" }, finish_reason: "stop" }], usage: { prompt_tokens: 1, completion_tokens: 1, total_tokens: 2 } }));
    }
  });
  let created = false;
  try {
    await new Promise((resolve) => upstream.listen(0, "127.0.0.1", resolve));
    const probe = await fetch(`http://127.0.0.1:${upstream.address().port}/`, {
      signal: AbortSignal.timeout(1000),
    });
    assert.equal(probe.status, 404);
    assert.equal(results.upstreamCalls, 0, "a loopback GET is not an inference attempt");
    const portProbe = http.createServer();
    await new Promise((resolve) => portProbe.listen(0, "127.0.0.1", resolve));
    const port = portProbe.address().port;
    await new Promise((resolve) => portProbe.close(resolve));
    fs.writeFileSync(path.join(dir, "config.yaml"), `host: "127.0.0.1"
port: ${port}
auth-dir: "/tmp/auths"
api-keys: ["synthetic-client", "synthetic-other"]
codex-api-key:
  - api-key: synthetic-codex
    base-url: "http://127.0.0.1:${upstream.address().port}"
    models:
      - name: "gpt-6-luna"
        alias: "admission-probe"
remote-management:
  disable-control-panel: true
logging-to-file: false
passthrough-headers: false
request-retry: ${requestRetry}
max-retry-credentials: 1
max-retry-interval: 30
transient-error-cooldown-seconds: 3
openai-compatibility:
  - name: "recovery-probe"
    base-url: "http://127.0.0.1:${upstream.address().port}/v1"
    api-key-entries:
      - api-key: "synthetic-upstream"
    models:
      - name: "recovery-probe"
        alias: "recovery-probe"
`, { mode: 0o600 });
    execFileSync("docker", ["run", "-d", "--name", name, ...(admission ? ["-e", "CPA_CODEX_ADMISSION=1"] : []), "--user", `${process.getuid()}:${process.getgid()}`, "--network", "host", "--read-only", "--tmpfs", "/tmp", "--cap-drop", "ALL", "--security-opt", "no-new-privileges:true", "-v", `${dir}/config.yaml:/CLIProxyAPI/config.yaml:ro`, image, "./CLIProxyAPI", "-config", "/CLIProxyAPI/config.yaml", "--local-model"], { stdio: "pipe" });
    created = true;
    const base = `http://127.0.0.1:${port}`;
    let healthy = false;
    for (let index = 0; index < 80; index += 1) {
      try { healthy = (await fetch(`${base}/healthz`, { signal: AbortSignal.timeout(1000) })).ok; } catch {}
      if (healthy) break;
      await wait(250);
    }
    assert.ok(healthy, "isolated image must start");
    const request = async () => {
      const started = performance.now();
      const response = await fetch(`${base}/v1/chat/completions`, {
        method: "POST", signal: AbortSignal.timeout(10000),
        headers: { Authorization: "Bearer synthetic-client", "Content-Type": "application/json" },
        body: JSON.stringify({ model: "recovery-probe", messages: [{ role: "user", content: "synthetic" }] }),
      });
      const record = { status: response.status, retryAfter: response.headers.get("retry-after"), body: await response.json(), durationMs: Math.round(performance.now() - started) };
      results.responses.push(record);
      assert.equal(response.headers.get("x-synthetic-private"), null);
      return record;
    };
    let recovered;
    if (requestRetry === 0) {
      assert.equal((await request()).status, 503);
      const blocked = await request();
      assert.equal(blocked.status, 503);
      assert.match(blocked.body.error.message, /auth_unavailable/);
      assert.ok(Number(blocked.retryAfter) > 0 && Number(blocked.retryAfter) <= 3, "temporary recovery must retain Retry-After with passthrough disabled");
      assert.equal(results.upstreamCalls, 1, "blocked selection must not call upstream");
      await wait(Number(blocked.retryAfter) * 1000 + 50);
      recovered = await request();
    } else {
      recovered = await request();
      assert.equal(results.responses.length, 1, "one client request must contain the retry");
    }
    assert.equal(recovered.status, 200);
    assert.equal(recovered.body.choices[0].message.content, "RECOVERED");
    assert.equal(results.upstreamCalls, 2);
    if (admission) {
      const send = async (stream, key) => {
        const response = await fetch(`${base}/v1/responses`, {
          method: "POST", signal: AbortSignal.timeout(10000),
          headers: { Authorization: `Bearer synthetic-${key}`, "Content-Type": "application/json" },
          body: JSON.stringify({ model: "admission-probe", stream, input: "synthetic" }),
        });
        const text = await response.text();
        if (response.status === 200) assert.match(text, /resp_fixture/);
        return { status: response.status, seconds: Number(response.headers.get("retry-after")) };
      };
      const cold = await send(true, "client");
      results.cold = cold;
      assert.equal(cold.status, 429);
      assert.ok(cold.seconds > 0 && cold.seconds <= 61);
      assert.equal(results.codexStarts, 0);
      await wait(cold.seconds * 1000 + 50);
      // Alternate both authenticated callers and both response modes. This
      // reaches the real HTTP transport without using a live subscription.
      for (let index = 0; index < 200; index++) {
        const next = await send(index % 2 === 0, index % 2 ? "other" : "client");
        assert.equal(next.status, 200, `start ${index + 1} failed with ${next.status}`);
      }
      results.refusal = await send(false, "other");
      assert.equal(results.refusal.status, 429);
      assert.ok(results.refusal.seconds > 0 && results.refusal.seconds <= 61);
      assert.equal(results.codexStarts, 200);
    }
    results.status = "pass";
  } catch (error) {
    results.status = "fail";
    results.error = error instanceof assert.AssertionError ? error.message : error.name;
    process.exitCode = 1;
  } finally {
    if (created) {
      results.containerLog = execFileSync("docker", ["logs", name], { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
      execFileSync("docker", ["rm", "-f", name], { stdio: "ignore" });
    }
    await new Promise((resolve) => upstream.close(resolve));
    fs.rmSync(dir, { recursive: true });
    fs.writeFileSync(out, `${JSON.stringify(results, null, 2)}\n`, { flag: "wx", mode: 0o600 });
    console.log(JSON.stringify({ test: results.test, status: results.status, upstreamCalls: results.upstreamCalls, error: results.error }));
  }
}

main().catch((error) => { console.error(error.name); process.exitCode = 1; });
