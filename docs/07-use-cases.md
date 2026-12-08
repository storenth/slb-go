# 07 - Use cases (the practical anchor)

Every feature must serve one of these cases. Each case has an acceptance test; a milestone is "done for the product" when its cases pass on real hardware (Raspberry Pi or small Debian box). Cases are hypotheses: confirm them with real users in your own region and language.

| # | Case | Needs | Acceptance test | Milestone |
|---|------|-------|-----------------|-----------|
| 1 | **One public IP, several self-hosted apps on port 443**, chosen by hostname (files, photos, git, home automation) | TLS passthrough + SNI routing (hostname to service), health checks | `curl --resolve app1.example:443:VIP` reaches app1's server, `app2.example` reaches app2's; unknown host follows the configured default (reject or default service) | SNI routing |
| 2 | **One app on 2..N servers**: stays up when one dies, maintenance without downtime | pools, round-robin / least-conn, health probes, `drain` | kill one backend: 100 client connections succeed; drain a backend: existing connections finish, new ones go elsewhere | 2a, 2b, 3 (+1f done) |
| 3 | **File transfer (FTP/FTPS passive) on N servers** | service with several listeners, `client_ip` affinity, per-service long `idle` | control and data connections of one client reach the same backend; transfer longer than the default idle survives | affinity |
| 4 | **Office/home DNS with two resolvers** (UDP + TCP 53) | UDP flows, same service as TCP, health, HA | queries keep resolving when one resolver stops; UDP and TCP of one client share a backend when affinity is on | UDP |
| 5 | **Remote desktop / terminal servers for a small office** (RDP over TCP 3389) | `client_ip` affinity, `drain`, health | same client IP returns to the same server; a failed server is skipped; drain lets sessions end | affinity |
| 6 | **SLB node dies**: the second unit takes over | keepalived pair, config sync, `slb health` | unplug node 1: VIP moves within a few seconds, NEW connections succeed, the drop of existing connections is documented | HA |
| 7 | **Easy setup for a non-expert**: first boot to working service in minutes, no Internet needed | appliance image, first-boot wizard, web UI, offline install | a person with the quick-start card configures case 2 without a terminal (timed) | packaging, UI, image |

**MVP (v0.1):** cases 1 and 2, plus the CLI part of case 7 (offline `.deb`, `slb init`). Cases 3, 4, 5 and 6 come after. The HA pair is optional.

Candidates, not committed: MQTT/IoT broker, IP-camera streams (RTSP over TCP), game or VoIP servers (UDP, server-initiated flows are not supported).

Out of scope for this device: HTTP-level features (TLS termination, caching, WAF, path routing), active-active stateful failover.
