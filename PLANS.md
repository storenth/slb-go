# PLANS.md

Roadmap only. Each milestone has a one-shot prompt in `prompts/`; do not re-run a finished one. Finish a milestone (all checks in AGENTS.md green) before starting the next, then update the Status column.

| # | Milestone | Status | Prompt | Done when |
|---|-----------|--------|--------|-----------|
| 1 | Go skeleton + proxy + round-robin + `slb status` | done | `prompts/m01-skeleton.md` | TLS passthrough works against dummy backends; `slb status` reads the Unix socket |
| 1b | Reconcile with service/affinity model | done | `prompts/m01b-reconcile.md` | Audit report written; config uses `services[]`/`listeners[]`/`affinity`; checks green |
| 1c | Run without root: control socket path resolution | done | `prompts/m01c-dev-run.md` | `slb run` and `slb status` work without root on a non-Linux dev machine |
| 1d | Status shows listener port; manual smoke test | done (Linux gate moved to 1i) | `prompts/m01d-status-port.md` | Smoke test passes on macOS; `go test -race ./...` green |
| 1e | Daemon logging, readable CLI errors, dev socket default | done | `prompts/m01e-logging-and-cli-errors.md` | `slb run` logs startup and errors; `slb status` with no flags works against `slb run` and fails readably when the daemon is down |
| 1f | Dial retry on another backend + passive ejection (pulled forward from M3) | done | `prompts/m01f-dial-retry.md` | With one backend down, 100 client connections all succeed; the dead backend is ejected after 3 failures |
| 1g | Config cleanup: remove global `timeouts.dial`, add per-service `idle` override, strict unknown-key errors | done | `prompts/m01g-config-timeouts.md` | Precedence and unknown-key tests green |
| 1h | Idle timeout enforcement proven by behavioural tests | done | `prompts/m01h-idle-diagnose.md`, then `prompts/m01h-idle-enforcement.md` | Idle connection closed after about `idle`; active connection never closed; close reason logged at debug |
| 1k | Hot-path audit (read-only): copy path facts, allocations, locks, syscalls, loopback benchmark, ranked bottlenecks | **next (run now, no hardware needed)** | `prompts/m01k-hotpath-audit.md` | `docs/audit-hotpath.md` written; decision on 1j |
| 1i-ci | Linux CI gate: Debian 12 Docker on macOS, `go test -race ./...` on linux/amd64, cross-compile arm64 | **next (parallel with 1k, no hardware)** | `prompts/m01i-ci.md` | Tests green on linux/amd64; `CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build` succeeds |
| 2a | Config validate (errors name the JSON path), `show`, `diff`, hot reload (SIGHUP and `slb config reload`), last-known-good; draft `routers[]` schema in docs/06 | next | `prompts/m02a-config-reload.md` | Invalid config never replaces the running one; reload keeps open connections; `routers[]` schema documented |
| 2b | `slb backend list/enable/disable/drain` (+ `--wait`), backend states in status | todo | `prompts/m02b-backend-drain.md` | Drain lets existing connections finish; max wait enforced |
| 3 | Health: active probes (interval 2 s, fall 3, rise 2), re-admission, `slb health` | todo | | Dead backend detected and re-admitted by probes |
| 4 | SNI routing: `routers[]` hostname to service, ClientHello peek (use case 1) | todo | | Case 1 acceptance test passes |
| 5 | Packaging: systemd unit, `.deb` (arm64, amd64), fully offline install, no outbound calls | todo | | Clean Debian or Pi install works with no Internet |
| 6 | `slb init`: basic interactive wizard (service name, listen port, backends) | todo | | **v0.1 MVP**: cases 1 and 2 plus the CLI part of case 7 |
| 7 | Web UI v1 on the control API (local network only, auth, CSRF; validate-preview-apply-rollback) | todo | | Case 2 configurable without a terminal |
| 8 | Affinity `client_ip` + backend `weight`, `least_conn`, `p2c` | todo | | Cases 3 and 5 pass; `algorithm` rejected when affinity is not `none` |
| 9 | UDP forwarding under the same service/affinity model | todo | | Case 4 passes |
| 10 | Optional HA pair: `slb ha init` (keepalived), pairing, `config push` | todo | | Case 6 passes |
| 11 | Appliance image (Debian or Armbian) with first-boot wizard | todo | | Case 7 timed test |
| 12 | PROXY protocol v2 (optional), `slb conns` | idea | | Tests green |
| 1i-pi | Physical Pi gate: board qualification (iperf3, connection rate, soak) on real hardware | blocked (needs board) | `prompts/m01i-pi-gate.md` | Board qualified in `docs/benchmarks/<board>.md` |
| 1j | Optional: chunked splice with idle enforcement, A/B switch `SLB_COPY_MODE` (only if 1i-pi shows the need) | idea | `prompts/m01j-copy-path.md` | Integrity and idle tests pass in both modes; A/B numbers recorded |

**Order:** 1k + 1i-ci (run now, in parallel, no hardware), then 2a, 2b, 3, 4, 5, 6 = v0.1 MVP. After the MVP: 7, 8, 9, then the optional 10 and 11. When the board arrives: 1i-pi. Adopt 1j only if 1i-pi shows throughput < 900 Mbit/s AND `slb` CPU > 70%.

**Audience:** a home or small office with 2 to 4 self-hosted servers. A single SLB node is a complete product; the HA pair is optional. Use cases and acceptance tests: `docs/07-use-cases.md`.
