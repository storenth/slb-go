# Milestone 2b prompt: runtime backend control and drain

One-shot prompt. Run after 2a. Keep it as is.

```text
Read AGENTS.md and docs/04-cli-and-ui.md (section "Backend states and drain") first.

Task: Milestone 2b only. Runtime backend control. No add/remove commands (edit the config and reload), no health probes.

Do:
1. Backend states: up, disabled, draining, ejected (from 1f). New connections go only to `up` backends. `ejected` ones are used only by the existing fail-open rule; `disabled` and `draining` are never used, even by fail-open. If every backend is disabled or draining, close the client connection and log a rate-limited warning.
2. Commands: `slb backend list|enable|disable|drain <host:port> [--service NAME] [--wait] [--timeout DURATION]`. `--service` may be omitted only when there is exactly one service. `list` prints state, active connections, and since when.
3. drain: no new connections; existing ones continue. After the service setting `drain.max_wait` (default 5m, validated like the other durations, documented in docs/06) the remaining connections are closed and the backend becomes disabled. `--wait` blocks and prints progress until drained: exit 0 when drained, exit 4 on timeout (add exit code 4 to the CLI documentation if missing).
4. disable: no new connections, and existing connections to it are closed immediately. enable: back to up (clears disabled and draining).
5. Admin states are runtime only (reset on daemon restart) and survive a config reload for unchanged backends.
6. Control API endpoints for the above. `slb status` shows each backend's state and since when; draining shows its remaining active connections.
7. Logging: info on every state change, naming the action and that it came from the CLI.

Tests (fake clock, no long sleeps): drain stops new connections and lets existing ones finish; max_wait force-closes; disable closes active connections; enable restores; behaviour when all backends are disabled; fail-open never uses disabled or draining; state survives reload; --wait exit codes 0 and 4; status shows states; no goroutine leaks.

Constraints: standard library + cobra only, no sudo. Run targeted tests first, then go test -race ./... once, plus gofmt and go vet. If any command runs longer than 2 minutes, stop and report. List each command with its result.
```
