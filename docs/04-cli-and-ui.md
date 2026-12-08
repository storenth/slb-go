# 04 - CLI contract and UI rules

## CLI contract (do not rename commands without asking)
The CLI controls the running daemon via the Unix socket `/run/slb/slb.sock` (mode `0660`), never by editing process state directly. The config file is the source of truth for persistence.

```text
slb init                      # generate /etc/slb/config.json interactively
slb run                       # daemon entrypoint (systemd)
slb status [--json]           # VIP owner, services, backends, connection counts
slb health                    # local health for keepalived (exit 0/1, <1s)
slb config show|validate|diff|reload|push
slb backend list|enable|disable|drain <addr> [--service NAME] [--wait]   # add/remove later; for now edit the config and `slb config reload`
slb ha init|status            # render keepalived.conf, show VRRP state
slb conns [--backend X]       # live connections, pins
```
- Commands that return data support `--json`; exit codes are documented and tested.
- `drain` stops new connections to a backend and lets existing ones finish, up to a configured maximum wait.
- `config push` validates locally, copies to the peer node over SSH, and triggers a reload there.

## UI rules (web UI milestone)
- Same control API as the CLI; feature parity required. Embed assets with `embed`.
- Safe by default: bind to localhost or the management interface, authentication required, CSRF protection, audit log, no secrets in responses.
- Every change: validate, preview diff, apply, auto-rollback if health fails.
- Ask before adding any frontend framework.

## Status counters (definitions)
- Listener `total`: client connections accepted. `active`: connections currently being proxied.
- Backend `total`: connection attempts routed to this backend, INCLUDING failed ones. `failed`: attempts that could not connect (a subset of `total`). Established connections = `total` - `failed`.
- With dial retry (milestone 1f), a client connection that fails on one backend and succeeds on another counts as one failed attempt on the first and one attempt on the second; the listener counts the client connection once.
- Invariant used in tests: sum of backend `total` >= listener `total`, with equality when no retries happen.

## Backend states and drain (milestone 2b)
- States: `up`, `disabled` (admin), `draining` (admin), `ejected` (automatic, from failures). New connections go only to `up` backends. `ejected` ones are used only by the fail-open rule; `disabled` and `draining` are never used, even then.
- `drain`: no new connections; existing ones continue. After the service's `drain.max_wait` (default 5m) the remaining connections are closed and the backend becomes `disabled`. `--wait` blocks until drained or `max_wait`: exit 0 when drained, 4 on timeout.
- `disable`: no new connections, and existing connections to it are closed immediately. `enable` returns it to `up`.
- Admin states are runtime only (reset when the daemon restarts) and survive a config reload for unchanged backends.
- If every backend is `disabled` or `draining`, new client connections are closed with a rate-limited warning.
- Exit codes: 0 ok, 1 error, 2 usage, 3 daemon unreachable, 4 timeout.
