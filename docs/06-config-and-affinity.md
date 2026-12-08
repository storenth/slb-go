# 06 - Config reference (draft) and affinity examples

Status legend: [now] implemented, [affinity] planned for the affinity milestone, [sni] planned for the SNI milestone, [udp] planned for the UDP milestone. The authoritative example is `config/dev.json`; if this doc and the validator disagree, fix the doc.

## Shape
```json
{
  "services": [
    {
      "name": "web",
      "listeners": [{"address": "127.0.0.1", "protocol": "tcp", "port": 8443}],
      "backends":  [{"host": "127.0.0.1", "port": 9443}, {"host": "127.0.0.1", "port": 9444}],
      "affinity": "none",
      "dial": {"timeout": "3s", "max_attempts": 3, "budget": "5s"},
      "ejection": {"consecutive_failures": 3, "base_time": "30s", "max_time": "5m"}
    }
  ],
  "timeouts": {"idle": "5m"}
}
```
- **Precedence:** `idle` = service value, then global `timeouts.idle`, then built-in default (5m). `dial.*` and `ejection.*` exist only per service, with built-in defaults; there is no global `timeouts.dial`. Unknown config keys are errors.
- **`algorithm`** (optional, [affinity]): `round_robin` (default) | `least_conn` | `p2c`. Valid ONLY when `affinity` is `none`. Backends may carry a `weight` (default 1) [affinity].

## What affinity does
Affinity decides whether a client's connections are balanced independently or kept together.
- `none` [now]: every new connection is balanced on its own (round-robin today). Two curls from the same machine go to different backends.
- `client_ip` [affinity]: all connections from the same client IP, to ANY listener of the service, go to the same backend.

Decision (affinity milestone):
1. `affinity != none` means selection is a deterministic hash (rendezvous) of the key over the eligible backends; both HA nodes compute the same answer with no shared state. `algorithm` must then be omitted (validation error otherwise).
2. A local pin table (client key to backend, `pin.ttl` default 5 min, refreshed by any live flow) keeps a client where it is while it has connections, also while its backend drains, and avoids flip-flopping after a failed backend recovers.
3. If the hashed backend is down or ejected, the next backend in the hash ranking is used (same on both nodes).
4. Failover to the other SLB node loses pins; hashing gives the same answer unless the backend set changed.
5. Cost: many users behind one NAT share one backend (skew). Show clients-per-backend in `slb status`.

## Mapping: affinity to selection method [affinity]
| `affinity` | Selection method | Notes |
|---|---|---|
| `none` | `algorithm`: `round_robin` (default), `least_conn`, `p2c`; weights from backend `weight` | every connection decided independently |
| `client_ip` | weighted rendezvous hash on the client IP, plus the local pin table | all listeners of the service share the key; ranked fallback list |

Why rendezvous hashing and not plain modulo hashing or Maglev: modulo reshuffles most clients when a backend is added or removed; Maglev targets very large scale and speed; rendezvous is simple, moves only the clients of the changed backend, and yields a ranked fallback order that both HA nodes agree on.
Which fits what: `none` works for any stateless TCP or UDP service. Use `client_ip` whenever a session spans several connections or ports (FTP, DNS over UDP and TCP, SIP), or the app keeps session state in memory.

## SNI routers [sni]
One listener (for example :443) can send different hostnames to different services. The router reads the server name from the unencrypted TLS ClientHello and forwards the bytes untouched (TLS is never terminated).
```json
{
  "services": [
    {"name": "photos", "backends": [{"host": "10.0.0.11", "port": 443}, {"host": "10.0.0.12", "port": 443}]},
    {"name": "files",  "backends": [{"host": "10.0.0.21", "port": 443}]}
  ],
  "routers": [
    {
      "name": "https",
      "listener": {"address": "0.0.0.0", "protocol": "tcp", "port": 443},
      "routes": [
        {"sni": "photos.home.example", "service": "photos"},
        {"sni": "*.files.home.example", "service": "files"}
      ],
      "default": "reject"
    }
  ]
}
```
Rules (decided now so the schema does not need a refactor later):
1. A service has direct `listeners`, or is referenced by a router (pool-only), or both; at least one.
2. Pool, health, ejection, drain, affinity, idle and dial settings stay on the service. `slb backend ... --service NAME` works for pool-only services.
3. Matching is case-insensitive: exact name first, then `*.suffix` wildcard (most specific wins). No SNI (non-TLS, very old clients), hidden SNI (ECH) or no match goes to `default`: a service name or `reject` (the default).
4. ClientHello peek: 64 KiB cap and a short read timeout (docs/01); peeked bytes are replayed to the backend unchanged.
5. A listener address and port belongs to only one service or router (the existing overlap check applies).
6. The `client_ip+sni` affinity mode is dropped: SNI routing picks the service, `client_ip` affinity picks the backend inside it.

## Timers (they are different things)
| Setting | Scope | Default | Meaning |
|---|---|---|---|
| `dial.timeout` | service | 3s | max time to connect to ONE backend attempt |
| `dial.budget` | service | 5s | max total time for all attempts of one client connection |
| `idle` / `timeouts.idle` | per-service override / global default | 5m | closes an ESTABLISHED connection that carried no bytes in either direction for this long (frees sockets and ports, drops dead peers) |
| `ejection.*` | service | 3 failures, 30s, 5m | how long a failing backend is skipped |
| `pin.ttl` [affinity] | service | 5m | how long a client IP to backend mapping is remembered after the client's last flow ended |

`idle` is about one connection; `pin.ttl` is about remembering a client. Idle caution: an FTP control connection carries no bytes while a long data transfer runs, so a transfer longer than `idle` would lose its control connection. Give FTP a longer per-service idle (for example `"idle": "1h"`). The same goes for SSH, database pools and sparse WebSockets, or use TCP keepalive.

## Examples
**Stateless website** (any backend can answer anything):
```json
{"name": "web", "listeners": [{"protocol": "tcp", "port": 443}], "backends": [...], "affinity": "none"}
```
**Passive FTP** (control + data ports must reach the same backend) [M4, port ranges]:
```json
{
  "name": "ftp",
  "listeners": [
    {"protocol": "tcp", "port": 21},
    {"protocol": "tcp", "port_range": "30000-30100"}
  ],
  "backends": [{"host": "10.0.0.11", "port": 21}, {"host": "10.0.0.12", "port": 21}],
  "affinity": "client_ip"
}
```
(The exact range field name is whatever the config validator defines; check `docs` and tests when the affinity milestone lands. Today a port range or any affinity other than `none` is rejected at startup.)
Backend-side settings are required too, for example vsftpd: `pasv_address=<VIP>`, `pasv_min_port=30000`, `pasv_max_port=30100`; open the same range on the backends' firewalls and use the same range on every backend. Active-mode FTP is not supported.

**Sticky sessions without cookies** (app keeps sessions in memory; one TLS listener): `"affinity": "client_ip"`.
**DNS over UDP and TCP** [udp]: listeners `udp:53` and `tcp:53`, `"affinity": "client_ip"`.
**One VIP, several hostnames** [sni]: see "SNI routers" below.

## Testing affinity locally
All local test clients are `127.0.0.1`, so with `client_ip` every curl lands on the same backend. That is the expected result and the first test. To simulate other clients use other source addresses: on Linux `curl --interface 127.0.0.2 ...` works as is; on macOS first add an alias (`sudo ifconfig lo0 alias 127.0.0.2 up`). Expect: same source IP, always the same backend; different source IPs spread across backends.
