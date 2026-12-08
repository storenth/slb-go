# 06 - Config reference and affinity examples

Status legend: [now] implemented, [M4] milestone 4 (SNI routing + affinity), [M9] UDP milestone. The authoritative example is `config/dev.json`; if this doc and the validator disagree, fix the doc.

## Top-level shape
```json
{
  "routers": [],           // [M4] SNI hostname routing; see below
  "services": [ ... ],     // one or more; each is a pool + listeners + affinity
  "timeouts": {"idle": "5m"},
  "control": {"socket": "/run/slb/slb.sock"},
  "max_port_range_size": 256
}
```

## Services
```json
{
  "name": "web",
  "listeners": [{"address": "0.0.0.0", "protocol": "tcp", "port": 8443}],
  "backends": [
    {"host": "192.168.1.20", "port": 8443},
    {"host": "192.168.1.21", "port": 8443}
  ],
  "affinity": "none",
  "dial": {"timeout": "3s", "max_attempts": 3, "budget": "5s"},
  "ejection": {"consecutive_failures": 3, "base_time": "30s", "max_time": "5m"},
  "idle": "5m"
}
```

### Fields
| Field | Scope | Default | Notes |
|---|---|---|---|
| `name` | service | required | unique |
| `listeners[]` | service | required (unless pool-only for a router [M4]) | `address`, `protocol` (tcp/udp), `port` or `port_range` |
| `backends[]` | service | required | `host` + `port`; duplicates rejected |
| `affinity` | service | `none` | `none` [now] or `client_ip` [M4]. `client_ip+sni` was **dropped**: SNI picks the service, `client_ip` picks the backend. |
| `algorithm` | service [M4] | `round_robin` | `round_robin` \| `least_conn` \| `p2c`. Valid ONLY when `affinity` is `none`. |
| `dial.timeout` | service | 3s | max time for one backend attempt |
| `dial.budget` | service | 5s | max total time for all attempts of one connection |
| `dial.max_attempts` | service | 3 | max backends tried |
| `ejection.*` | service | 3 / 30s / 5m | see Timers |
| `idle` | service | (global) | per-service override; must be > 0 (validator rejects <= 0) |
| `weight` | backend [M4] | 1 | for weighted selection |

### Idle rule (important)
`idle` must be **positive**. The validator rejects `idle <= 0` (there is no "off" setting). This is because idle's job is closing dead connections (bots, half-open sockets, dead peers), not toggling splice. If a service needs effectively-no-idle (long-lived sparse connections), set a large value: `"idle": "8760h"` (a year).

**Why this matters for performance:** the copy function uses `io.Copy` (splice-capable, zero-copy on Linux) only when `idle <= 0`. Since the validator forbids that, production always uses a user-space read/write loop with a 32 KB buffer. This is fast enough at 1 Gbps (the NIC is the ceiling), but not zero-copy. Reclaiming splice without giving up idle is the optional milestone 1j (chunked `io.CopyN` with per-chunk deadlines). See `docs/02-linux-io.md`.

### Precedence
- `idle`: service value -> global `timeouts.idle` -> built-in default (5m).
- `dial.*` and `ejection.*` exist only per service, with built-in defaults. There is no global `timeouts.dial` (removed in 1g; a removed key tells you where it moved).
- Unknown config keys are errors.

## Routers (SNI routing) [M4]
A router maps TLS hostnames on a shared listener to pool-only services. This is **use case 1**: one public IP, several self-hosted apps on port 443, chosen by hostname.

```json
{
  "routers": [
    {
      "name": "web",
      "listener": {"address": "0.0.0.0", "protocol": "tcp", "port": 443},
      "peek_timeout": "5s",
      "default": "reject",
      "routes": [
        {"hostname": "git.example.com",   "service": "git"},
        {"hostname": "photos.example.com", "service": "photos"},
        {"hostname": "*.example.com",      "service": "catchall"}
      ]
    }
  ],
  "services": [
    {"name": "git",     "backends": [{"host": "192.168.1.20", "port": 8443}], "affinity": "none"},
    {"name": "photos",  "backends": [{"host": "192.168.1.21", "port": 8443}], "affinity": "none"},
    {"name": "catchall","backends": [{"host": "192.168.1.22", "port": 8443}], "affinity": "none"}
  ]
}
```

### Router fields
| Field | Default | Notes |
|---|---|---|
| `name` | required | unique |
| `listener` | required | one listener (address + protocol + port) shared by all routes |
| `routes[]` | required | list of `{hostname, service}` |
| `routes[].hostname` | required | exact name, or `*.suffix` wildcard |
| `routes[].service` | required | must reference a service in `services[]` |
| `default` | `reject` | `reject` or a service name. Used when: no SNI, hidden SNI (ECH), or no route matches. |
| `peek_timeout` | 5s | max time to read the ClientHello for SNI |

### Matching order
1. Exact hostname match.
2. `*.suffix` wildcard match (longest suffix wins).
3. `default` (reject, or the configured service).

### ECH caveat
Encrypted Client Hello (ECH) hides the real hostname behind a dummy outer SNI. When ECH is active, matching falls to `default`. This is graceful but means SNI routing is not future-proof. Do not build regex matching or complex rules — exact + wildcard + default is enough.

### Why routers[] is separate from services[]
Services stay "listeners + pool + affinity." Routers map hostname -> service on a shared listener. This keeps the existing model intact for non-SNI services (DNS UDP, FTP) and contains the M4 change. Services used only by routers have no direct listeners (pool-only).

## Affinity
Affinity decides whether a client's connections are balanced independently or kept together.
- `none` [now]: every new connection is balanced on its own (round-robin today). Two curls from the same machine go to different backends.
- `client_ip` [M4]: all connections from the same client IP, to ANY listener of the service, go to the same backend.

(`client_ip+sni` was dropped. SNI picks the service via a router; `client_ip` picks the backend within it.)

### Selection method [M4]
| `affinity` | Selection method | Notes |
|---|---|---|
| `none` | `algorithm`: `round_robin` (default), `least_conn`, `p2c`; weights from `weight` | every connection decided independently |
| `client_ip` | weighted rendezvous hash on the client IP, plus local pin table | all listeners of the service share the key; ranked fallback list |

Why rendezvous hashing: modulo reshuffles most clients when a backend changes; Maglev targets very large scale. Rendezvous is simple, moves only the clients of the changed backend, and yields a ranked fallback order both HA nodes agree on.

### Pin table [M4]
- `pin.ttl` (default 5m, refreshed by any live flow): keeps a client where it is while it has connections, also while its backend drains.
- If the hashed backend is down or ejected, the next backend in the hash ranking is used (same on both nodes).
- Failover to the other SLB node loses pins; hashing gives the same answer unless the backend set changed.
- Cost: many users behind one NAT share one backend (skew). Show clients-per-backend in `slb status`.

## Timers (they are different things)
| Setting | Scope | Default | Meaning |
|---|---|---|---|
| `dial.timeout` | service | 3s | max time to connect to ONE backend attempt |
| `dial.budget` | service | 5s | max total time for all attempts of one client connection |
| `idle` (service) / `timeouts.idle` (global) | per-service / global | 5m | closes an ESTABLISHED connection that carried no bytes in either direction for this long |
| `ejection.consecutive_failures` | service | 3 | after N consecutive dial failures, the backend is ejected |
| `ejection.base_time` | service | 30s | first ejection lasts 30s; subsequent multiply by streak (30s, 60s, 90s, ...) |
| `ejection.max_time` | service | 5m | ejection duration cap |
| `pin.ttl` [M4] | service | 5m | how long a client-to-backend mapping is remembered after the last flow |
| `peek_timeout` [M4] | router | 5s | max time to read the ClientHello for SNI |

`idle` is about one connection; `pin.ttl` is about remembering a client. Idle caution: an FTP control connection carries no bytes while a long data transfer runs, so a transfer longer than `idle` loses its control connection. Give FTP a longer per-service idle (e.g. `"idle": "1h"`). Same for SSH, database pools, sparse WebSockets, or use TCP keepalive.

## Examples

**Stateless website** (any backend can answer anything):
```json
{"name": "web", "listeners": [{"address": "0.0.0.0", "protocol": "tcp", "port": 443}], "backends": [...], "affinity": "none"}
```

**One IP, several HTTPS hostnames** (use case 1) [M4]:
```json
{
  "routers": [{
    "name": "web",
    "listener": {"address": "0.0.0.0", "protocol": "tcp", "port": 443},
    "routes": [
      {"hostname": "git.example.com", "service": "git"},
      {"hostname": "photos.example.com", "service": "photos"}
    ],
    "default": "reject"
  }],
  "services": [
    {"name": "git", "backends": [{"host": "192.168.1.20", "port": 443}], "affinity": "none"},
    {"name": "photos", "backends": [{"host": "192.168.1.21", "port": 443}], "affinity": "none"}
  ]
}
```

**Passive FTP** (control + data ports to same backend) [M8, port ranges]:
```json
{
  "name": "ftp",
  "listeners": [
    {"address": "0.0.0.0", "protocol": "tcp", "port": 21},
    {"address": "0.0.0.0", "protocol": "tcp", "port_range": {"start": 30000, "end": 30100}}
  ],
  "backends": [{"host": "10.0.0.11", "port": 21}, {"host": "10.0.0.12", "port": 21}],
  "affinity": "client_ip",
  "idle": "1h"
}
```
Backend-side: `pasv_address=<VIP>`, `pasv_min_port=30000`, `pasv_max_port=30100`; open the same range on backends' firewalls. Active-mode FTP is not supported.

**DNS over UDP and TCP** [M9]: listeners `udp:53` and `tcp:53`, `"affinity": "client_ip"`.

## Testing affinity locally
All local test clients are `127.0.0.1`, so with `client_ip` every curl lands on the same backend. That is the expected result and the first test. To simulate other clients use other source addresses: on Linux `curl --interface 127.0.0.2 ...`; on macOS first add an alias (`sudo ifconfig lo0 alias 127.0.0.2 up`). Expect: same source IP, always the same backend; different source IPs spread across backends.

## NAT reflection
LAN clients hitting the public hostname through the router's NAT reflection show up as the router's LAN IP, defeating `client_ip` affinity. Fix with split-horizon DNS: the internal name resolves straight to the SLB's LAN IP (or VIP), bypassing NAT reflection. Document this in the setup wizard.
