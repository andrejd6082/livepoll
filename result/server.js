const express = require("express");
const http = require("http");
const os = require("os");
const path = require("path");
const { Pool } = require("pg");
const { Server } = require("socket.io");

const OPTION_A = process.env.OPTION_A || "Docker";
const OPTION_B = process.env.OPTION_B || "Kubernetes";
const PORT = process.env.PORT || 8080;

const pool = new Pool({
  host: process.env.DB_HOST || "db",
  user: process.env.POSTGRES_USER || "livepoll",
  password: process.env.POSTGRES_PASSWORD || "livepoll",
  database: process.env.POSTGRES_DB || "votes",
});

const app = express();
const server = http.createServer(app);
const io = new Server(server);

app.get("/", (_req, res) => res.sendFile(path.join(__dirname, "views", "index.html")));
app.get("/healthz", (_req, res) => res.send("ok"));

async function getTotals() {
  try {
    const { rows } = await pool.query("SELECT vote, COUNT(id)::int AS count FROM votes GROUP BY vote");
    const totals = { a: 0, b: 0 };
    rows.forEach((r) => { totals[r.vote] = r.count; });
    return totals;
  } catch (err) {
    // Table does not exist until the worker creates it; treat as zero votes.
    return { a: 0, b: 0 };
  }
}

// Push fresh totals to every open browser once per second.
setInterval(async () => {
  io.emit("totals", { ...(await getTotals()), optionA: OPTION_A, optionB: OPTION_B, host: os.hostname() });
}, 1000);

server.listen(PORT, () => console.log(`Result service listening on port ${PORT}`));
