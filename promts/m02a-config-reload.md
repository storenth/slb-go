# Milestone 2a prompt: config validation, inspection and hot reload

One-shot prompt. Paste in a fresh agent session. Keep it as is; do not add conversation.

```text
Read AGENTS.md, docs/04-cli-and-ui.md and docs/06-config-and-affinity.md first.

Task: Milestone 2a only. Config validation, inspection and hot reload. No backend commands, no health probes, no SNI routers.

Do:
1. Config errors name the JSON path, for example `services[0].afinity: unknown field` and `services[1].backends[2].port: must be 1-65535`. Syntax errors give line and column. Report all validation errors (at most 20), not only the first. Keep the existing moved-key message for timeouts.dial.
2. `slb config validate [--config PATH]`: parse and validate the file without contacting the daemon; errors to stderr; exit 0 or 1.
3. `slb config show [--json]`: the config the running daemon uses (from the control API) plus a short config version hash, load time and source path. `slb config diff [--config PATH]`: what a reload would change versus the running config (services, listeners, backends added, removed, changed), or "no changes".
4. `slb config reload` and SIGHUP: re-read the daemon's config file, validate, then apply atomically. If anything fails (invalid file, a new listener cannot bind) apply nothing, keep the last-known-good config, log an error, and return the error to the CLI (exit 1).
5. Apply rules: unchanged listeners keep their sockets and connections; removed listeners stop accepting while existing connections finish; new listeners start; added or removed backends update the pool (removed backends get no new connections, existing ones continue); per-service settings (idle, dial, ejection) are re-resolved; counters of unchanged backends are preserved (identity: service name + host:port).
6. `slb status` shows the config version, load time and the result of the last reload (ok or the error text).
7. Logging: info "reload started" and "reload succeeded" with a diff summary; error on failure.

Tests: path-naming errors in nested arrays; multi-error report; syntax error line and column; validate exit codes; diff output; reload keeps an open connection alive; reload routes traffic to a newly added backend; removal stops new connections only; invalid config keeps the old one; bind failure rolls everything back; SIGHUP path; counters preserved.

Constraints: standard library + cobra only, no sudo. Run targeted tests first (go test -race ./internal/state/... ./internal/control/... ./internal/proxy/...), then go test -race ./... once, plus gofmt and go vet. If any command runs longer than 2 minutes, stop and report. List each command with its result.
```
