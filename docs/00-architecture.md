# Architecture

## Product shape
A self-hosted load-balancer appliance (Raspberry Pi or small Debian box) that sits behind the router. **The control plane (CLI, web UI, config validation, HA rendering) is the product.** The data plane (the thing that moves bytes) sits behind an interface and can be replaced.

```text
   CLI (slb ...)        Web UI (later)
          \                /
           v              v
        Control API (Unix socket, /run/slb/slb.sock)
                    |
        Config + validation + rollback + keepalived rendering
                    |
        DataPlane interface  --->  (see "Data plane options")
```

## Deployment topology (behind the router)
The SLB is a LAN device. It does not touch the WAN side. The router owns the public IP and does port-forwarding to the SLB's LAN IP.

```text
Internet
   |
   | (ISP, ~1 Gbps)
   |
[ Router ]  owns the public IP; port-forwards public:443 -> slb-lan-ip:443
   |
   | (LAN, e.g. 192.168.1.0/24)
   |
   +--- [ SLB ]  192.168.1.10 (Pi 5 or small Debian box)
   |       |
   |       +--- [ Backend A ]  192.168.1.20:8443
   |       +--- [ Backend B ]  192.168.1.21:8443
   |       +--- [ Backend C ]  192.168.1.22:8443
   |
   +--- [ other LAN devices ]
```

One NIC is enough. The SLB uses proxy mode (see below), so replies return through the SLB and backends need no special configuration. Gigabit Ethernet is full duplex, so a single port carries traffic in both directions.

## How the proxy works (proxy mode, not NAT/DSR)
SLB uses **user-space proxy mode**: for each client connection it opens a separate TCP connection to the chosen backend and copies bytes between the two. This is the only method that needs zero backend configuration and works behind a consumer router doing port-forwarding.

| Method | How it works | Backends see | Needs backend config? | SLB uses it? |
|---|---|---|---|---|
| IPVS NAT (kernel) | Rewrites dst IP, backend replies via LB | LB's IP | Yes (route replies via LB) | No |
| IPVS DSR/DR (kernel) | Rewrites dst MAC, backend replies directly | Client's IP | Yes (loopback VIP + ARP) | No |
| **User-space proxy (SLB)** | Accepts TCP, opens new TCP to backend, copies bytes | LB's LAN IP | **No** | **Yes** |

Two separate TCP legs per client connection: `client <-> SLB` and `SLB <-> backend`. Bytes are copied between them with `io.Copy` (splice-capable on Linux) or, when idle enforcement is on (the default), a user-space read/write loop with a 32 KB buffer. TLS is never terminated: the ClientHello may be peeked for SNI routing, but bytes are forwarded unchanged.

```text
CLIENT              ROUTER              SLB                 BACKEND
  |                    |                  |                    |
  | -- TCP SYN:443 --> | (port-forward)   |                    |
  |                    | -- TCP SYN:443 ->|                    |
  |                    |                  | (pick backend)     |
  |                    |                  | -- TCP SYN:8443 -->|
  |                    |                  | <-- SYN-ACK -------|
  |                    | <-- SYN-ACK -----|                    |
  | <-- SYN-ACK ------ |                  |                    |
  |                    |                  |                    |
  | ==== ClientHello (SNI: app.example) ===> (peek, pick svc) =>|
  |                    |                  |                    |
  | <============== TLS application data (splice/copy) ========>|
  | <== FIN (half-close on each side) =========================>|
```

## Terms
- **SLB node:** one machine running `slb` (+ `keepalived` for the optional HA pair). In HA mode: exactly two, MASTER carries traffic, BACKUP waits.
- **Backend:** a real server behind the SLB (PC, VM, container). 1 to many per service.
- **Proxied connection:** one client connection plus the backend connection opened for it (2 TCP legs). Per client connection, not per backend.
- **Service:** backend pool + affinity + direct listeners (see below).
- **Router (SNI, milestone 4):** a listener that maps hostnames to services. Separate from `services[]`.

## Optional HA topology
When a second SLB node is added, the only change is the LAN IP the router forwards to:

```text
Router --port-forward--> VIP 192.168.1.100 (owned by MASTER only)
                              |
              +---------------+---------------+
              |                               |
        [ SLB Node 1 ]                  [ SLB Node 2 ]
         MASTER (owns VIP)               BACKUP (idle)
              |
         [ Backends ]
```

- `keepalived` runs on both nodes and manages the VIP via VRRP.
- Only the MASTER answers on the VIP; the BACKUP just listens.
- The router's port-forward target is the **VIP**, not either node's physical IP.
- On MASTER failure, BACKUP takes the VIP within a few seconds; new connections go to BACKUP. **Existing connections on the dead node are dropped** (no state replication).
- VRRP needs a shared L2 segment (same switch/VLAN). Wi-Fi/mesh can break VRRP multicast; use wired for the HA pair.
- HA covers only the SLB. The router, switch, and ISP remain single points of failure.

## Data plane options (decision: B, see ADR-001)
`keepalived` (VRRP/VIP) is the HA layer. HAProxy, Envoy, IPVS and nginx are interchangeable data planes that sit behind it. The common pairings are keepalived+HAProxy and keepalived+IPVS.

| Option | Pros | Cons |
|---|---|---|
| A. Own proxy in Python `asyncio` (rejected) | Fast to prototype; full control | Per-byte user-space copy, single event loop, venv packaging; lowest ceiling |
| **B. Own proxy in Go (single static binary), CHOSEN** | Good concurrency/throughput; one binary embeds CLI, daemon, UI; easy `.deb` | Still user-space copy (splice possible, see copy-path rule) |
| C. Orchestrate `keepalived` + Linux IPVS (kernel L4) | Fastest and most mature; keepalived provides VRRP, health, IPVS | NAT needs backends to route replies via LB; DR needs backend ARP config; no SNI/PROXY/L7; UDP NAT is conntrack-heavy |
| D. Orchestrate HAProxy (TCP) + keepalived | Mature; SNI, PROXY protocol, stats | UDP only in commercial HAProxy; we maintain config rendering |
| E. Orchestrate Envoy + keepalived | Mature L4/L7; SNI, TCP/UDP, PROXY | Verbose xDS config to generate; heavier runtime; no VIP failover of its own |

## Service model and affinity
A **service** is the unit of configuration: one or more **direct listeners** (protocol plus port or bounded port range), one backend pool, one balancing algorithm, one **affinity policy**. Affinity scope is the service, never a single listener, so related flows on different ports stay together (FTP control + passive data, DNS UDP + TCP).

```text
service "ftp":
  listeners: tcp:21, tcp:30000-30100
  backends:  10.0.0.11, 10.0.0.12
  affinity:  client_ip
```
Backend selection order: (1) local pin for this client IP (honored even for draining backends), (2) deterministic hash. See `docs/01-net-theory.md`.

Limits of the user-space proxy: one listener socket per port, so port ranges must be bounded and small. Wide or unbounded ranges, port-0 services and protocol helpers belong to a future IPVS data-plane backend. Active-mode FTP and ALGs are out of scope for the MVP.

## SNI routing (milestone 4)
SNI routing lets one listener (typically :443) serve multiple TLS hostnames, each mapped to a different service. This is **use case 1** (one public IP, several self-hosted apps by hostname) and the most practical case for home/small-office self-hosting.

**Architecture decision: `routers[]` is a separate top-level concept, not an extension of `services[]`.**

```text
routers[]:
  - name: "web"
    listener: 0.0.0.0:443
    routes:
      - hostname: "git.example.com"  -> service "git"
      - hostname: "photos.example.com" -> service "photos"
      - hostname: "*.example.com"    -> service "catchall"
    default: reject
    peek_timeout: 5s

services[]:
  - name: "git"     (no listeners; pool-only, used by the router)
  - name: "photos"  (no listeners; pool-only)
  - name: "catchall" (no listeners; pool-only)
```

- Matching order: exact hostname first, then `*.suffix` wildcard, then `default`.
- `default` is `reject` unless configured otherwise. No SNI, hidden SNI (ECH), or no match goes to `default`.
- Services that only a router uses have **no direct listeners** of their own (pool-only).
- The `client_ip+sni` affinity mode is **dropped**. SNI now picks the service; `client_ip` picks the backend within it. One fewer concept.
- The ClientHello is peeked once (up to `peek_timeout`), the hostname is read, the exact bytes are replayed to the chosen backend, then pure copying resumes.

**ECH caveat:** SNI routing relies on a visible ClientHello. Encrypted Client Hello (ECH), now shipping in Firefox and Chrome behind flags, hides the real hostname behind a dummy outer SNI. When ECH is active, SNI routing cannot see the real hostname and the connection falls to `default`. This is graceful (reject or default service) but means SNI routing is not future-proof. Do not over-invest in SNI complexity (regex matching, etc.) — exact + wildcard + default is enough.

## NAT reflection and client-IP affinity
LAN clients hitting the public hostname through the router's NAT reflection show up as the router's LAN IP, which defeats `client_ip` affinity for them. PROXY protocol cannot help (consumer routers don't send it) and X-Forwarded-For is impossible in passthrough. **The fix is split-horizon DNS:** the internal name resolves straight to the SLB's LAN IP (or VIP), bypassing the router's NAT reflection. Document this in the setup wizard.

## Decisions
1. **No Consul in MVP.** Static config synced with `slb config push` (HA pair). The `StateProvider` interface keeps Consul possible later.
2. **Both nodes bind the VIP** (proxy mode): needs `net.ipv4.ip_nonlocal_bind=1`.
3. **Deterministic stickiness plus a local pin table.** Consistent hashing (client IP) gives the same mapping on both nodes with no shared state. Stick tables are lost on failover.
4. **Passthrough only.** No cookie/header stickiness. SNI may be read from the ClientHello; bytes are forwarded unchanged.
5. **Client IP visibility.** In proxy mode backends see the SLB's LAN IP unless PROXY protocol v2 is enabled (per backend, off by default).
6. **UDP.** Flow table with idle timeout. Flows break on failover (no replication in MVP).
7. **Split-brain.** Unicast VRRP over a reliable wired path. Preempt policy: decide before the HA milestone.
8. **UI** talks only to the control API; the CLI has feature parity. Changes are validate, preview, apply, auto-rollback.
9. **Not for public clouds** (VRRP and gratuitous ARP are blocked).
10. **Offline-first.** No telemetry, no license server, no update ping. The device works fully offline. Updates install from local media.
11. **Hardware-agnostic.** One static Go binary for arm64 and amd64. A board is supported only if it meets the minimums in docs/05 and passes the qualification.

## ADR-001: data plane and language (DECIDED: Go)
Context: product value is operations UX. The first plan assumed a Python proxy, not chosen against alternatives.
Decision: Go for CLI, daemon and later UI, in one static binary. User-space proxy (option B) behind a `DataPlane` interface. `io.Copy` between TCP conns can use `splice`; goroutines use all cores; packaging is a single file.
Consequences: IPVS (C), HAProxy (D) and Envoy (E) backends remain possible later via the interface, notably for high-throughput or UDP cases. Re-check this decision against the Pi gate benchmark and real usage.

### ADR-002: copy path and idle enforcement
The validator rejects `idle <= 0`, so idle is always enforced. The current `copyWithIdle` function uses `io.Copy` (splice path) only when `idle <= 0`, which is unreachable in production. Therefore production uses a user-space read/write loop with a 32 KB buffer and per-read deadlines. This is fast enough at 1 Gbps (the NIC is the ceiling, not the CPU), but not zero-copy.

The splice path can be reclaimed without giving up idle: chunked `io.CopyN(dst, src, ~1 MiB)` with `SetReadDeadline(now+idle)` per chunk and a shared last-activity time. This is milestone 1j (optional), adopted only if the Pi gate shows throughput < 900 Mbit/s AND `slb` CPU > 70%. See `docs/02-linux-io.md` and `docs/05-performance.md`.

### ADR-003: not a C rewrite
A C rewrite would not remove the user-space copy (C also reads and writes between two connections). C's real gains (no goroutine stacks, no GC) matter only at connection counts far beyond a 2-4 server office. C's costs (memory-safety risk in internet-facing parsers like ClientHello, slower dev, harder cross-compile) are real. If rates beyond gigabit ever matter, the right move is an in-kernel `DataPlane` backend (IPVS or eBPF, where the small BPF part is C), not a C rewrite of the proxy. Rust is the memory-safe alternative if native code is ever needed.

## Recommended reading
- Stevens, Fenner, Rudoff: *UNIX Network Programming, Vol. 1*; Stevens, Fall: *TCP/IP Illustrated, Vol. 1*; Kerrisk: *The Linux Programming Interface*
- Google SRE book (load balancing); Maglev paper; Mitzenmacher, *The Power of Two Choices*
- RFC 5798 (VRRPv3), RFC 9293 (TCP), RFC 8446 (TLS 1.3), RFC 9460 (ECH), HAProxy PROXY protocol spec
- keepalived and Linux IPVS (`ipvsadm`) documentation
