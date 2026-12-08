# AGENTS.md

## Project overview
**SLB**: a self-hosted load-balancer appliance (Raspberry Pi or any small ARM/amd64 Debian box) that sits behind the router and balances a home or small office's own services across 1..N servers. Works fully offline. Value = easy, safe operations (CLI, later web UI). Sized for small-business scale (`docs/05-performance.md`); correctness first.
- **Language:** Go. One static binary `slb` (CLI + daemon + later embedded UI). Debian 12+.
- **Data plane:** our own user-space L4 proxy. TCP passthrough (NEVER terminate TLS); UDP later. Behind a `DataPlane` interface.
- **HA (optional):** Active-Backup pair. `keepalived` owns the VIP and runs `slb health` via `vrrp_script`. A single SLB node is a complete product; HA is a later milestone.
- **State (MVP):** `FileStateProvider` (hot-reloaded JSON) behind a `StateProvider` interface.
- **Control plane:** HTTP+JSON over a Unix socket; CLI and UI are thin clients, no business logic in them.

## Runtime stack
Go binary + `keepalived` + the Linux kernel. Nothing else. HAProxy, Envoy, IPVS and Consul are NOT used in the MVP (benchmark or future options only).

## Docs index (read before related work)
`docs/00-architecture.md` topology, service model, decisions | `docs/01-net-theory.md` TCP/TLS/VRRP/related flows | `docs/02-linux-io.md` Go net, kernel, systemd | `docs/03-product-scope.md` positioning, protocol checklist | `docs/04-cli-and-ui.md` CLI contract, UI rules | `docs/05-performance.md` sizing, terms, speed-up rules | `docs/06-config-and-affinity.md` config reference, routers, affinity examples | `docs/07-use-cases.md` use cases and acceptance tests | `docs/references.md` sources | `PLANS.md` milestones (prompts are in `prompts/`)

## Layout
`cmd/slb/` | `internal/{proxy,balancer,state,control,health,ha,cli,ui}` | `scripts/` | `config/` | `docs/` | `prompts/`

## Commands
- Build: `go build -o bin/slb ./cmd/slb` | Run: `go run ./cmd/slb run --config config/dev.json` | Certs: `./scripts/gen_certs.sh`
- Human-only (root): `apt-get install keepalived iproute2 tcpdump`, `./scripts/tune_kernel.sh`. Never run `sudo` yourself.

## Definition of done (all must pass)
1. `gofmt -l .` prints nothing; `go vet ./...` clean
2. `golangci-lint run` (if not installed, say so)
3. `go test -race ./...`

In your final report list each command above with its result (pass, fail or skipped, and why). New balancer, CLI command, UI action, or health check ships with tests. Integration tests use dummy TLS/UDP backends on localhost (no root, no real VIP). Bug fixes start with a failing test.

## Code rules
- Platform: develop and test on macOS, deploy on any arm64 or amd64 Linux board that meets the minimums in docs/05. No architecture-specific code; a board is supported only with a `docs/benchmarks/<board>.md` qualification. Linux-specific code (syscalls, socket options, sysctl) goes behind `//go:build linux` with a portable fallback; `go build ./...` and `go test ./...` must keep working on macOS. Linux results are what count.
- Idiomatic Go; wrap errors with `%w`; no panics in the data path; no global mutable state.
- `internal/proxy`: standard library only. Third-party allowed: `cobra`, and only inside `internal/cli`. Anything else: ask first.
- Target hardware includes a Raspberry Pi (linux/arm64, 1-4 GB RAM): static builds with `CGO_ENABLED=0` for linux/amd64 and linux/arm64; keep idle memory small; avoid frequent disk writes (logs go to stderr/journald, write config only on change).
- Every goroutine has an owner and a `context.Context`; no leaks (tests check).
- Daemon logs via `log/slog` to stderr: info = startup/config/shutdown, warn = rate-limited backend errors, debug = per-connection. Text on a terminal, JSON otherwise (`--log-level`, `--log-format`). Never log secrets.
- CLI commands print `slb: <message>` to stderr with a documented exit code; they do not emit slog lines. Bash: `#!/usr/bin/env bash` + `set -euo pipefail`.

## Network rules (why: docs/01, docs/02)
- Close both connections on every exit path; reset, broken pipe and EOF are normal.
- Half-close: on EOF in one direction call `CloseWrite()` on the other side and keep copying the opposite direction.
- Copy path: idle enforcement is mandatory (`idle` must stay > 0, there is no "off" setting), so today production uses the user-space read/write loop with per-read deadlines and ONE shared last-activity time for both directions (a one-way download must not look idle). Splice is allowed only as chunked `io.CopyN(dst, src, chunk)` between plain `*net.TCPConn` with the same shared activity time and a deadline refresh per chunk, and only if the gate benchmark justifies it (docs/05). Count bytes from the copy results and prove byte-exact integrity under stalls. The validator rejects `idle <= 0`, so the plain `io.Copy` splice path is unreachable in production today; see `docs/02-linux-io.md`.
- Hot path hygiene: no global lock or per-byte allocation per connection event (atomics or sharded counters, pooled buffers, O(1) selection); never call SetReadBuffer/SetWriteBuffer (it disables TCP autotuning; tune with sysctl); no per-connection logging above debug; set `GOMEMLIMIT` in the systemd unit.
- Mandatory configurable timeouts: dial, ClientHello peek, idle (see the copy-path rule).
- **Service model:** service = backend pool + one affinity policy (`none`, `client_ip`) + direct listeners (protocol + port or bounded range). SNI routers (milestone 4) map hostnames on a shared listener to pool-only services. Affinity scope is the service, never one listener.
- **Selection order:** (1) local pin for this client IP (also for draining backends), (2) deterministic hash (fixed hash function, no per-process seeds, sorted iteration). Pins are per-node and never required for correctness after failover.
- `algorithm` (`round_robin`|`least_conn`|`p2c`) is valid only with affinity `none`; `client_ip` uses weighted rendezvous hashing. Timers: `dial.*` and `ejection.*` per service; `idle` global default with per-service override (docs/06).
- `drain` waits up to a configured maximum, then closes. Never rebalance existing connections.
- Dial failure: retry on a DIFFERENT eligible backend (max 3 attempts, 5 s total budget, connect-phase failures only, never after bytes were forwarded; replay peeked ClientHello bytes). Eject after 3 consecutive failures; never eject the last backend (fail-open). Defaults and rationale: `docs/01-net-theory.md`.
- Backend probes run on BOTH nodes with hysteresis; `slb health` is separate (local, <1s, exit 0/1).
- PROXY protocol v2: optional, per backend, off by default.
- Out of scope for MVP: protocol helpers/ALGs (e.g. FTP PASV rewriting), active-mode FTP, wide port ranges. Never write protocol-specific (FTP etc.) code in the data path; FTP is only an acceptance test.

## HA, kernel, config
- `net.ipv4.ip_nonlocal_bind=1` via `/etc/sysctl.d/99-slb.conf`. `slb ha init` renders unicast VRRP with a `vrrp_script` running `slb health` (`interval`, `fall`, `rise`); output mode `0600`.
- systemd: non-root user, `AmbientCapabilities=CAP_NET_BIND_SERVICE`, `LimitNOFILE`, `RuntimeDirectory=slb`, `GOMEMLIMIT` set.
- Everything must run without root in dev. Control socket path: `--socket` > `SLB_SOCKET` > config `control.socket` > default (docs/02-linux-io.md).
- Appliance rules: offline-first (no runtime calls to the Internet unless the user configures them; no telemetry, no license checks, no update pings); vendor Go dependencies (`go mod vendor`) so builds work offline; UI strings must be localizable (en, ru); support config backup/restore; write only to `/etc/slb` and `/var/lib/slb` (root filesystem may be read-only).
- Never hardcode VIPs, interfaces, secrets or backend IPs: `/etc/slb/config.json` + env overrides. Validate before applying a reload; on failure keep last-known-good.

## Boundaries
- Never: make outbound network calls to external services (telemetry, license checks, update pings); the device must work fully offline. Never: terminate TLS, run `sudo`, touch host `/etc` or live sysctl, commit generated certs, secrets, binaries (`bin/`, `dist/`) or `.bak` files.
- Ask first: new dependencies, changing `StateProvider`/`Balancer`/`DataPlane` interfaces, renaming CLI commands, adding a UI framework, large rewrites.
- Small focused diffs; update docs and tests in the same change. Keep scratch files out of the repo root.
