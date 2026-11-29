# UACS LivePoll

A real-time voting app, deployed three ways: on virtual machines, with Docker and on Kubernetes.
Course project for *Introduction to Virtualization and Container Systems* (UACS, 2026/27).

The audience votes from their phones and the results update live on the projector.

## Architecture

```
 Voters' phones ──HTTP──▶ vote ──push──▶ Redis ──pop──▶ worker
                                                          │ insert
                                                          ▼
 Projector ◀──WebSocket── result ◀──reads totals──── PostgreSQL
```

| Service | Technology | Role | Port on your laptop |
| --- | --- | --- | --- |
| vote | Python 3.12, Flask, gunicorn | Voting page, pushes votes to Redis | 8080 |
| result | Node.js 20, Express, Socket.IO | Live results page | 8081 |
| worker | Python 3.12 | Moves votes from Redis to PostgreSQL | none |
| redis | Redis 7 | Queue | internal only |
| db | PostgreSQL 16 | Stores votes (one row per voter) | internal only |

## Quick start (Docker Compose)

Requirements: Docker Desktop (or Docker Engine) and Git.

```bash
git clone https://github.com/andrejdimit/livepoll.git
cd livepoll
cp .env.example .env          # local passwords; .env is never committed
docker compose up --build
```

- Vote: http://localhost:8080
- Results: http://localhost:8081

Each voter gets a cookie, so voting again changes your vote instead of adding a new one.
To test with several voters, use different browsers or private windows.

Useful commands:

```bash
docker compose ps                 # what is running
docker compose logs -f worker     # watch votes being processed
docker stats                      # CPU and memory per container
docker compose down               # stop (votes are kept in the db-data volume)
docker compose down -v            # stop and delete all votes
```

To change the two options, edit `OPTION_A` and `OPTION_B` in `docker-compose.yml`.

## Repository layout

```
vote/      Flask voting app + Dockerfile
result/    Node.js results app + Dockerfile
worker/    Python worker + Dockerfile
docker-compose.yml
.env.example
```

Coming next, one folder per team member's layer:

| Folder | Layer | Owner |
| --- | --- | --- |
| `vm/` | Vagrant + VirtualBox VMs | Andrej D. |
| `docker-compose.yml`, Dockerfiles | Docker | Viktor Nikolovski |
| `k8s/`, `helm/` | Kubernetes | Dimitar Klifov |
| `monitoring/` | HPA, Prometheus, Grafana | Matej Bazerkovski |
| `.github/workflows/` | CI/CD | Andrej Cvetkovski |

## How we work

1. Pull before you start: `git pull`
2. Work on your own branch: `git checkout -b <your-layer>` (for example `k8s`)
3. Commit small steps with clear messages, then `git push -u origin <your-layer>`
4. Open a pull request on GitHub; one teammate reviews it before it is merged into `main`
5. Never commit passwords or the `.env` file

## AI usage

Parts of this project were drafted with the help of an AI assistant (Claude).
All code is reviewed, tested and understood by the team. Details are in the LLM reflection in our documentation.
