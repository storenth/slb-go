# 03 - Product scope and positioning

## Core scenario
A self-hosted load-balancer appliance that sits behind the router in a home or small office. It balances the owner's own TCP (later UDP) services across 2 to 4 servers. No cloud, no account, no telemetry, no license server. One static Go binary runs on a Raspberry Pi or any small Debian box; a second unit can be added later for optional HA.

```text
Clients -> Router (port-forward) -> SLB (Pi / small Debian box) -> your 2..4 servers
```

## Target user
A home or small office with 2 to 4 self-hosted servers (file sync, git, photos, home automation, remote desktop, DNS). No dedicated network engineer. Needs "set it up in an afternoon" that is safe to operate: validated config changes, drain-before-maintenance, clear status.

A single SLB node is a complete product. The HA pair (a second unit) is optional and comes later.

## Positioning
Not "a faster load balancer." It is **a guided, offline-first L4 load balancer for self-hosted services, with a CLI (and later a UI).** Wins on: setup wizard, validated changes with rollback, drain-and-upgrade workflow, plain-language status, SNI routing for one-IP-many-hosts, and built-in keepalived pairing (optional).

## Regional context (Russia)
Cloud services and popular foreign platforms are blocked or restricted in Russia, and import of foreign devices/services is restricted by law. This creates demand for self-hosted, offline-first alternatives. SLB is designed for this: no cloud dependency, no foreign license server, localizable UI (en, ru), runs on locally-available ARM hardware. The legal side (import rules, certification) must be checked locally before selling hardware or appliances. This is a tailwind for distribution, not a change to the build order.

## Prior art (checked Nov 2026; re-verify before claims)
- HAProxy-WI: free, web GUI managing HAProxy, Nginx and Keepalived, with config push to peers. The closest free competitor in the "UI on HAProxy + keepalived" space.
- HAProxy Cluster Manager: self-hosted web UI, Let's Encrypt, active-passive keepalived VIP.
- SKUDONET CE / RELIANOID: full ADC with web GUI (Perl); original Zevenet repos are archived.
- **Envoy**: general-purpose L4/L7 proxy (TCP/UDP, SNI filter-chain matching, PROXY protocol). Config-heavy, aimed at service meshes; no VIP failover, no SMB-oriented UI. A data-plane reference, not a direct competitor.
- **keepalived + IPVS (LVS)**: the classic kernel L4 HA stack (TCP/UDP). No UI; what ALOHA's L4 mode builds on. A possible backend and benchmark baseline.
- OPNsense / pfSense HAProxy plugins: GUI for TCP mode and SSL passthrough; OPNsense nginx plugin has stream (incl. UDP) and PROXY protocol. Requires adopting a firewall platform.
- **HAProxy ALOHA** (commercial appliance): web UI, wizard, active/standby HA, config sync, UDP via embedded LVS. Closest direct competitor in "HA + UI + UDP"; pricing not researched (contact sales).
- Kemp, Loadbalancer.org, F5: commercial, not researched in detail.

## Honest gaps and risks
- The "UI on top of HAProxy + keepalived" space already has free options (HAProxy-WI). Differentiation is UX, safety, and offline-first — validated by real users, not assumed.
- Decided: own Go data plane behind a `DataPlane` interface (ADR-001). Orchestrating HAProxy/IPVS stays possible later; revisit after the Pi gate benchmark and real usage.
- UDP is not a gap by itself (ALOHA, nginx `stream`, IPVS all do it). The gap is an affordable, offline-first, SMB-friendly UX product.
- IPVS NAT-mode UDP limits: ~65k source ports per address, heavy conntrack load.
- Existing connections/flows drop on failover (no state replication in MVP).
- VRRP needs a shared L2 segment; not for public clouds. On a home/office LAN this is not a limitation.
- SNI routing (use case 1) is not future-proof: ECH hides the real hostname. The `default` fallback handles this gracefully.
- HA covers only the SLB. The router, switch, and ISP remain single points of failure.

## What this project is NOT
- Not a commercial product with a market gate. Funds come from elsewhere; the goal is a useful, practical tool. Build it, ship the appliance image, let adoption tell you whether there's a business later.
- Not a cloud load balancer. Public clouds are out of scope (VRRP/L2).
- Not an L7 proxy. No TLS termination, no HTTP routing, no caching, no WAF.
- Not a line-rate packet forwarder. XDP/eBPF, DPDK, IPVS are not planned for the MVP.

## Multi-connection protocols (FTP, SIP, TFTP, ...)
- Supported by design through the service model: several listeners, one pool, service-wide client-IP affinity.
- Presets planned for the UI/CLI (e.g. "FTP passive") that create the listeners and affinity and print the required backend settings (VIP in passive replies, fixed passive port range).
- Not supported in MVP: active-mode FTP, protocol-rewriting helpers, wide port ranges. Document these clearly in the UI.
- Client-IP affinity skews load behind NAT/CGNAT; show this in `slb status` (clients per backend).

## Will my protocol work? (compatibility checklist)
Ask four questions about the protocol:
1. **Who starts each flow?** If the client starts every flow toward the VIP, it can work. If the server starts a flow toward the client (active FTP, RTSP/SIP media sent by the server), the packets bypass a user-space proxy: not supported in the MVP.
2. **Are the ports fixed or in a small bounded range?** Fixed ranges work. Ports negotiated inside the control channel with an unbounded range need a protocol helper or a kernel (IPVS) service: not supported in the MVP.
3. **Does the payload carry an IP address or port the client will use** (FTP passive reply, SIP/SDP)? The backend must be configured to advertise the VIP and the fixed range. We cannot rewrite payloads (and cannot at all if encrypted).
4. **Do all flows come from the same client IP?** If yes, client-IP affinity keeps them on one backend. (NAT reflection can break this for LAN clients; use split-horizon DNS.)

| Protocol | MVP status | Notes |
|---|---|---|
| HTTPS by hostname (SNI) | Supported [M4] | One listener :443, `routers[]` maps hostname to service. ECH caveat applies. |
| FTP passive (TCP control + TCP data) | Supported with setup [M8] | VIP in PASV reply, bounded passive range, affinity `client_ip`. Reference test case. |
| FTPS passive | Supported with setup [M8] | Same, no payload inspection |
| FTP active | Not supported | Server-initiated data connection |
| DNS (UDP + TCP fallback) | Supported [M9] | One service, two listeners |
| TCP control + UDP data, client-initiated, bounded ports | Supported with setup [M9] | Same mechanism as FTP |
| RTSP with RTP over TCP (interleaved) | Supported | Single TCP connection |
| RTSP/SIP with server-sent UDP media | Not supported in MVP | Server-initiated UDP; future IPVS/DSR |
| TFTP | Not supported in MVP | Server replies from a new port; needs port-aware handling |
(From protocol knowledge, not verified in this session; confirm with tests before promising support.)
