# Docker Compose measurements - 2026-12-17 (Viktor, Docker improvements)

Machine: **MacBook Air M3 (Mac15,12), 8 GB RAM, macOS 27.2.1**, Docker Desktop 4.95.0, Engine 29.8.2,
Docker VM limited to 8 CPUs / 3.8 GB. This is **not** the Dell used for the rest of COMPARISON.md,
so compare "before" with "after" here, not with the Dell numbers (Apple Silicon builds arm64 images).

"Before" = `main` at 12100fd (single-stage `python:3.12-slim` for vote and worker, healthcheck only on db).
"After" = multi-stage builds on `python:3.12-alpine`, healthchecks on vote and result.

## Image sizes (`docker image inspect --format '{{.Size}}'`)

| image | before | multi-stage, still slim | after (multi-stage + Alpine) |
| --- | --- | --- | --- |
| livepoll/vote | 229 MB | 234 MB | **110 MB** (-52%) |
| livepoll/worker | 240 MB | 244 MB | **116 MB** (-52%) |
| livepoll/result | 208 MB | - | 208 MB (unchanged, already multi-stage) |

Multi-stage alone does not help here: `--no-cache-dir` was already used and nothing is compiled,
so there is no build junk to leave behind. The saving comes from the smaller Alpine base.

## Startup (`docker compose up -d --wait`)

| | before | after |
| --- | --- | --- |
| First run (`down -v`, `builder prune -af`, base images present, `--build`) | 13 s | 15 s (15.4, 14.8) |
| Restart (`down`, then `up -d --wait`) | 6 s | 7.5 s (7.4, 7.5, 7.5) |

"After" is ~1.5 s slower because `--wait` now waits until vote and result answer `/healthz`.
Before, `--wait` returned as soon as those containers were started, even if the app was not ready.
`start_interval: 1s` keeps this short; without it the first check waits a full 10 s interval
(restart measured 11 s).

## RAM per container (`docker stats --no-stream`, idle)

| container | before | after |
| --- | --- | --- |
| vote | 57.9 MB | 55.6 MB |
| worker | 25.1 MB | 25.5 MB |
| result | 16.2 MB | 18.2 MB |
| db | 27.6 MB | 29.4 MB |
| redis | 10.0 MB | 10.3 MB |
| **all** | **137 MB** | **139 MB** |

RAM does not change: a smaller image on disk does not mean the running process uses less memory.

## Demos checked

- `docker compose exec vote kill 1`: back and answering `/healthz` in ~1 s, RestartCount 1.
- `docker compose stop redis`: vote turns `(unhealthy)` within ~30 s, `(healthy)` again after `start redis`.
- `docker compose up -d --scale worker=3`: 9 votes split 3 / 3 / 3 across worker-1, -2, -3.
- `docker compose exec vote sh -c whoami`: `nobody`.
- Link on the vote page: `http://localhost:8081` locally, `http://<IP>:8081` when opened by IP,
  `RESULT_URL` when set.
