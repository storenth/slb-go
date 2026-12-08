# slb-go

A self-hosted Layer 4 load balancer for home labs and small family businesses, written in Go. It runs on a Raspberry Pi or any small Debian box behind your router and spreads your own services across 1..N servers: TCP passthrough (TLS is never terminated), UDP planned, optional Active-Backup failover with `keepalived`, and a simple CLI (web UI planned). No cloud, no account, no telemetry.

> **Heads-up:** on failover, existing TCP connections and UDP flows are dropped (no state replication); clients reconnect.

> **Status: early development.** Not production-ready. See [PLANS.md](PLANS.md) for what exists and what is planned.

## Why
Running two nodes with a floating IP in front of a few TCP/UDP services should not need a network engineer. `slb-go` aims for a guided, safe setup: validated config changes, drain-before-maintenance, clear status output.

It is sized for small-business loads, with measured limits in [docs/05-performance.md](docs/05-performance.md). For line-rate throughput or L7 features, use HAProxy, Envoy or IPVS.

## How it works
Typical setup: `Clients -> Router (port-forward) -> SLB (a small Debian box or Raspberry Pi) -> your servers`.

```text
Clients --> VIP (owned by MASTER) --> slb daemon --> backend servers
              ^ keepalived (VRRP) pairs Node 1 (MASTER) and Node 2 (BACKUP)
              keepalived runs `slb health` to decide who is MASTER
```
Details: [docs/00-architecture.md](docs/00-architecture.md).

## Features
| Feature | Status |
|---|---|
| TCP passthrough, round-robin, retry on another backend, passive ejection | working |
| Config validation and hot reload; `drain`, `enable`, `disable` per backend | in progress |
| Active health checks | planned |
| SNI routing: several hostnames on one port (TLS passthrough) | planned |
| Offline `.deb` packages and `slb init` wizard (v0.1) | planned |
| Web UI | planned |
| FTP/RDP-style affinity, weights | planned |
| UDP (DNS) | planned |
| Optional HA pair with keepalived | planned |

## Requirements
- Go (see `go.mod` for the minimum version)
- Debian 12+ for deployment, with `keepalived`
- Supported platform: Linux (Debian 12+ is the tested target). macOS: development and tests only. BSD: not planned (it would need CARP instead of VRRP/keepalived, a separate HA path).

## Quick start (development)
```bash
go build -o bin/slb ./cmd/slb
./scripts/gen_certs.sh                 # test certificates for dummy backends
./bin/slb run --config config/dev.json
./bin/slb status
```
Run the tests: `go test -race ./...`

Commands may change while the project is in early development.

## Configuration
Illustrative shape (the authoritative example is `config/dev.json`):
```json
{
  "services": [
    {
      "listeners": [{ "protocol": "tcp", "port": 8443 }],
      "backends": [{ "host": "127.0.0.1", "port": 9443 }],
      "affinity": "none"
    }
  ]
}
```

## Limitations
- Existing connections and UDP flows are dropped on failover (no state replication).
- No cookie or header stickiness (impossible without terminating TLS).
- Active-mode FTP and protocols that need payload rewriting are not supported.
- VRRP needs a shared L2 segment, so public clouds are generally not supported.
- Details and a protocol checklist: [docs/03-product-scope.md](docs/03-product-scope.md).

## Security
The control socket is `0660` and the daemon runs as a non-root user. Report vulnerabilities privately to the maintainer (add contact here) instead of opening a public issue.

## Contributing
Read [AGENTS.md](AGENTS.md) for the rules (they apply to humans and coding agents) and [docs/](docs/) for design notes. Before opening a pull request: `gofmt -l .`, `go vet ./...`, `golangci-lint run`, `go test -race ./...`.

## License
TODO: choose a license and add a `LICENSE` file.
