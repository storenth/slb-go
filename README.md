# slb-go

A self-hosted Layer 4 load balancer for home labs and small offices, written in Go. It runs on a Raspberry Pi (or any small Debian box) behind your router and spreads your own services across 2..N servers: TCP passthrough (TLS is never terminated), UDP planned, optional Active-Backup failover with `keepalived`, and a CLI-first workflow (web UI planned). No cloud, no account, no telemetry.

> **Heads-up:** on failover, existing TCP connections and UDP flows are dropped (no state replication); clients reconnect.

> **Status: early development.** Not production-ready. See [PLANS.md](PLANS.md) for what exists and what is planned.

## Why
A home or small office with 2 to 4 self-hosted servers needs to spread traffic across them without hiring a network engineer. `slb-go` aims for a guided, safe setup: validated config changes, drain-before-maintenance, clear status output, and (later) a setup wizard.

It is sized for small-business loads, with measured limits in [docs/05-performance.md](docs/05-performance.md). For line-rate throughput or L7 features, use HAProxy, Envoy or IPVS.

## How it works
Typical setup: `Clients -> Router (port-forward) -> SLB (a small Debian box or Raspberry Pi on the LAN) -> your servers`.

```text
Internet
   |
[ Router ]  owns the public IP, does port-forward: public:443 -> slb-lan-ip:443
   |
   +--- [ SLB ]  192.168.1.10 (Pi 5 or small Debian box, listens on :443)
   |       |
   |       +--- [ Backend A ]  192.168.1.20  (your git server)
   |       +--- [ Backend B ]  192.168.1.21  (your photo server)
   |       +--- [ Backend C ]  192.168.1.22  (your file sync)
   |
   +--- [ other LAN devices ]
```

The SLB is a user-space TCP proxy (proxy mode, not NAT/DSR). For each client connection it opens a separate connection to the chosen backend and copies bytes between the two. TLS is never terminated: the backend does the handshake. One NIC is enough because gigabit Ethernet is full duplex. Details: [docs/00-architecture.md](docs/00-architecture.md).

Optional HA pair:
```text
Router --port-forward--> VIP 192.168.1.100 (owned by MASTER only)
                              |
              +---------------+---------------+
              |                               |
        [ SLB Node 1 ]                  [ SLB Node 2 ]
         MASTER (owns VIP)               BACKUP (idle)
```

## Features
| Feature | Status |
|---|---|
| TCP passthrough, round-robin, retry on another backend, passive ejection | working |
| Config validation and hot reload; `drain`, `enable`, `disable` per backend | in progress |
| Active health checks | planned |
| SNI routing: several hostnames on one port (TLS passthrough) | planned |
| Offline `.deb` packages and `slb init` wizard (v0.1 MVP) | planned |
| Web UI | planned |
| FTP/RDP-style affinity, weights | planned |
| UDP (DNS) | planned |
| Optional HA pair with keepalived | planned |

## Requirements
- Go (see `go.mod` for the minimum version)
- Debian 12+ for deployment, with `keepalived` (only for the optional HA pair)
- Supported platform: Linux (Debian 12+). macOS: development and tests only. BSD: not planned.
- Minimum hardware (any board that meets these and passes the qualification in docs/05): 64-bit ARM or amd64, 4+ cores, 1 GbE wired, 2 GB RAM minimum (4 GB recommended). Reference board: Raspberry Pi 5 4 GB with NVMe.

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
      "name": "web",
      "listeners": [{"address": "0.0.0.0", "protocol": "tcp", "port": 8443}],
      "backends": [{"host": "127.0.0.1", "port": 9443}, {"host": "127.0.0.1", "port": 9444}],
      "affinity": "none",
      "dial": {"timeout": "3s", "max_attempts": 3, "budget": "5s"},
      "ejection": {"consecutive_failures": 3, "base_time": "30s", "max_time": "5m"}
    }
  ],
  "timeouts": {"idle": "5m"}
}
```
Full reference including SNI `routers[]` (milestone 4): [docs/06-config-and-affinity.md](docs/06-config-and-affinity.md).

## Limitations
- Existing connections and UDP flows are dropped on failover (no state replication).
- No cookie or header stickiness (impossible without terminating TLS).
- Active-mode FTP and protocols that need payload rewriting are not supported.
- VRRP needs a shared L2 segment, so public clouds are generally not supported.
- SNI routing relies on a visible ClientHello; Encrypted Client Hello (ECH), when adopted by clients, will hide the real hostname (the configured `default` handles this).
- Details and a protocol checklist: [docs/03-product-scope.md](docs/03-product-scope.md).

## Security
The control socket is `0660` and the daemon runs as a non-root user. The device is offline-first: no outbound calls to external services unless you configure them. Report vulnerabilities privately to the maintainer (add contact here) instead of opening a public issue.

## Contributing
Read [AGENTS.md](AGENTS.md) for the rules (they apply to humans and coding agents) and [docs/](docs/) for design notes. Before opening a pull request: `gofmt -l .`, `go vet ./...`, `golangci-lint run`, `go test -race ./...`.

## License
Apache License 2.0. See [LICENSE](LICENSE). (Add the `LICENSE` file before the first public release.)
