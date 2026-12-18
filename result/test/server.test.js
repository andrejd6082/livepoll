// Basic test for the result service, run with "npm test" (Node's built-in test runner).
// Starts the real server.js on a free port, without a database: the page and /healthz
// must still work, because getTotals() treats a missing database as zero votes.
const { test, before, after } = require("node:test");
const assert = require("node:assert");
const { spawn } = require("node:child_process");
const path = require("node:path");

const PORT = 18081;
const BASE = `http://127.0.0.1:${PORT}`;
let server;

before(async () => {
  server = spawn(process.execPath, [path.join(__dirname, "..", "server.js")], {
    env: { ...process.env, PORT: String(PORT), DB_HOST: "127.0.0.1" },
    stdio: "ignore",
  });
  // Wait up to 10 s for the server to answer.
  for (let i = 0; i < 50; i++) {
    try {
      await fetch(`${BASE}/healthz`);
      return;
    } catch {
      await new Promise((r) => setTimeout(r, 200));
    }
  }
  throw new Error("server.js did not start");
});

after(() => server.kill());

test("GET /healthz answers ok", async () => {
  const res = await fetch(`${BASE}/healthz`);
  assert.strictEqual(res.status, 200);
  assert.strictEqual(await res.text(), "ok");
});

test("GET / serves the results page", async () => {
  const res = await fetch(`${BASE}/`);
  assert.strictEqual(res.status, 200);
  assert.match(await res.text(), /<html/i);
});

test("Socket.IO client script is served", async () => {
  const res = await fetch(`${BASE}/socket.io/socket.io.js`);
  assert.strictEqual(res.status, 200);
});
