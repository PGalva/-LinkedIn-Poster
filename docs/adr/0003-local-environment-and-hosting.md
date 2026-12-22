# ADR-0003: How we bring the environment up — locally and, later, in the cloud

**Status:** Proposed
**Date:** 2026-10-28
**Deciders:** Pedro Barbosa

## Context

Today the whole stack runs with **Docker Desktop for Linux** + `compose.yaml`: one `api` container
(Rails) and one `ollama` container (local LLM, CPU only). It works, but the last weeks showed
recurring friction that has nothing to do with the code:

- the Docker Desktop daemon stops or is not started (`docker.sock: no such file or directory`);
- a stale network after recreating only one service (`network … not found`);
- a stale pid file after an abrupt stop (fixed in v0.7.1);
- Ollama is slow: Docker Desktop on Linux runs containers **inside a VM**, so the model shares the
  VM's CPU/RAM limits on top of being CPU-only.

Forces at play:

- **Single developer, single machine, learning project.** Simplicity beats scale.
- **The code is already provider- and runtime-agnostic** (ADR-0001): the API only needs
  `LLM_PROVIDER` / `OLLAMA_URL`. Changing how things run must not touch `lib/`.
- **The extension calls `http://localhost:9292`.** Whatever runs the API must expose that port.
- **Learning goals:** containers (Azure/AWS certifications), Rails, and LLM engineering.
- **No production users yet.** Cloud hosting is a future need (mobile testing, sharing a demo).

Kubernetes was ruled out up front: it solves multi-node orchestration and scaling, which a
one-person, two-service project does not have. Its operational cost would dominate the project.

## Decision

**Locally:** keep `compose.yaml` as the single description of the environment, but run it on
**Docker Engine (native)** instead of Docker Desktop, and run **Ollama natively** on the host
(systemd service), with the API container reaching it through `host.docker.internal`.

**In the cloud (when needed):** deploy the same image with **Kamal** (Rails 8's default deploy tool)
to a small VPS, using a hosted LLM (`LLM_PROVIDER=anthropic`) instead of Ollama. Revisit a managed
container platform (Azure Container Apps / AWS App Runner) if the certification path makes it useful.

## Options Considered

### Option A: Docker Desktop + Compose (status quo)

| Dimension | Assessment |
|-----------|------------|
| Complexity | Low to start, medium to keep running (daemon, VM, networks) |
| Cost | Free for personal use |
| Performance | Worst for Ollama: containers run inside a VM on Linux |
| Team familiarity | High — already in use |

**Pros:** nothing to change; GUI; same tool as macOS/Windows users.
**Cons:** the recurring daemon/socket/network issues; extra VM layer; slower local AI.

### Option B: Docker Engine (native) + Compose ✅ recommended for local

| Dimension | Assessment |
|-----------|------------|
| Complexity | Low — same `compose.yaml`, same commands |
| Cost | Free, open source |
| Performance | Native on Linux: no VM between containers and the CPU |
| Team familiarity | High — identical CLI (`docker compose …`) |

**Pros:** zero code or compose changes; no VM; starts with the OS (`systemctl enable docker`);
the standard on Linux servers and in certification material.
**Cons:** no GUI; must uninstall/disable Docker Desktop to avoid two daemons and two contexts.

### Option C: Podman + `podman compose`

| Dimension | Assessment |
|-----------|------------|
| Complexity | Medium — mostly compatible, small differences (networking, `host.docker.internal`) |
| Cost | Free, open source |
| Performance | Native, daemonless, rootless |
| Team familiarity | Low |

**Pros:** no daemon to crash; rootless by default (better security); OCI-compatible images.
**Cons:** compose compatibility gaps to debug; less common in tutorials; no clear gain over B here.

### Option D: No containers — native Ruby (mise/asdf) + native Ollama

| Dimension | Assessment |
|-----------|------------|
| Complexity | Low at runtime, medium to set up (Ruby 3.3, gems, system libs) |
| Cost | Free |
| Performance | Best |
| Team familiarity | High (Rails dev background) |

**Pros:** fastest feedback loop; `bin/rails server` and `bundle exec rake test` directly.
**Cons:** environment is no longer reproducible from a file; "works on my machine" risk; loses the
container practice that supports the certification goal. Fine as a *secondary* way to run tests.

### Option E (cloud): Kamal to a VPS ✅ recommended when we deploy

| Dimension | Assessment |
|-----------|------------|
| Complexity | Low–medium — one `config/deploy.yml`, built into Rails 8 |
| Cost | A small VPS (a few dollars/month) + hosted LLM usage |
| Scalability | One box; plenty for a personal tool |
| Team familiarity | Medium — Rails ecosystem, uses the same Docker image |

**Pros:** reuses our Dockerfile; zero-downtime deploys; SSL via its proxy; teaches real deployment.
**Cons:** you own the server (updates, firewall); Ollama on a cheap VPS is too slow → use a hosted LLM.

### Option F (cloud): PaaS (Render / Fly.io / Railway) or managed containers (Azure Container Apps, AWS App Runner)

| Dimension | Assessment |
|-----------|------------|
| Complexity | Low (PaaS) to medium (Azure/AWS: IAM, registry, networking) |
| Cost | Free tiers are limited; pay per use |
| Scalability | High, managed |
| Team familiarity | Low–medium; Azure/AWS aligns with the certification plan |

**Pros:** no server to maintain; Azure/AWS options double as certification practice.
**Cons:** more platform concepts than the project needs today; vendor-specific config.

## Trade-off Analysis

The pain today is **operational, not architectural**: the daemon and the VM layer of Docker Desktop.
Option B removes that layer while keeping everything that works (the compose file, the commands,
the container skills). Option D is faster but gives up reproducibility; Option C trades a known tool
for compatibility debugging with no matching benefit.

Running **Ollama natively** is the biggest performance win: the model gets the whole machine instead
of a VM slice, and it keeps running across `docker compose down`. The architecture already supports
it — `compose.yaml` declares `host.docker.internal:host-gateway`, and the adapter only reads
`OLLAMA_URL`. The `ollama` compose service stays available behind its profile for anyone who
prefers it.

For the cloud there is no need to decide now. When a deploy is needed (testing from the phone outside
the home network, a demo for recruiters), Kamal is the shortest path from our existing Dockerfile;
Azure Container Apps is the better pick if it serves the certification study at the same time.
In both cases the LLM moves to a hosted provider — a one-variable change thanks to ADR-0001.

## Consequences

- **Easier:** environment starts with the OS; fewer "socket/network not found" errors; faster local
  AI; the same commands keep working.
- **Harder:** Docker Desktop's GUI is gone; Ollama becomes a host service to update separately.
- **Before any cloud deploy:** the API has **no authentication** — add an access token (header checked
  in `ApplicationController`, sent by `background.js`) before exposing it beyond localhost.
- **Revisit:** if a GPU machine becomes available, or when Phase 5 adds a database (SQLite file
  needs a persistent volume in any container setup).

## Action Items

1. [ ] Uninstall/disable Docker Desktop; install Docker Engine + compose plugin; `systemctl enable --now docker`.
2. [ ] Install Ollama natively (`ollama` systemd service); `ollama pull llama3.2`.
       Native Ollama listens on `127.0.0.1` only, which containers cannot reach: set
       `OLLAMA_HOST=0.0.0.0` in a systemd override (`systemctl edit ollama`) and keep port 11434
       closed to the LAN in the firewall.
3. [ ] In `.env`: `OLLAMA_URL=http://host.docker.internal:11434`; start with `docker compose up -d`
       (no `--profile ollama`).
4. [ ] Update README "Getting started" with both ways (native Ollama recommended, compose profile optional).
5. [ ] Later (cloud): access token on the API → Kamal `config/deploy.yml` → `LLM_PROVIDER=anthropic`.
