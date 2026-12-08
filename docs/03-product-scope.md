# 03 - Product scope and positioning

## Target user
Small/mid-size on-prem business: 2 servers, a few TCP (later UDP) services, no dedicated network engineer. Needs "HA in an afternoon" that is safe to operate.

## Core scenario (the product in one picture)
```text
Internet / LAN clients --> Router (port-forward 443, 21, ...) --> SLB (VIP; can be a Raspberry Pi) --> backends (PCs, VMs, NAS, containers)
```
- Small office or home lab. The SLB sits BEHIND the router on the same LAN as the backends. One NIC is enough: proxy mode opens its own connection to the backend, so replies return through the SLB and backends need no network changes (unlike DSR/NAT modes of IPVS).
- Hardware: a Raspberry Pi (linux/arm64) or any small Debian box. Go cross-compiles to a single static binary, which suits this. Pi 4/5 have gigabit Ethernet (confirm on your board; older Pis do not).
- One SLB node already gives health checks, drain and a status view. A second node adds HA (VRRP/VIP) for SLB failure only: the router, switch and ISP stay single points of failure.
- Router notes: port-forwarding keeps the real client IP for internet clients. LAN clients using the public name need NAT reflection or split DNS; with reflection the SLB sees the router's IP, which defeats `client_ip` affinity for them. Behind CGNAT there is no inbound port-forward: a tunnel (WireGuard, Tailscale, a VPS) is needed and masks client IPs.
- HA on a home LAN: use wired Ethernet and unicast VRRP; Wi-Fi bridges and mesh systems can break multicast or delay ARP updates.
- SD cards wear out: log to journald/RAM, write config only when it changes.

## Product form: appliance, in two steps
1. **Software appliance first:** a flashable image and `.deb` for commodity hardware (Raspberry Pi, any small Debian box). No hardware business yet.
2. **Own device later,** only after pilot users ask for it. A physical product brings sourcing, certification, warranty, support and security-update duties; do not take them on before demand is shown.
- **Setup experience is the product:** plug into the router, power on, open `http://slb.local`, pick service templates (web, FTP, DNS, RDP, SSH), add backends, done. A second device pairs for HA with one action.
- **Scale:** a service takes N backends (PCs, VMs, NAS). Capacity is set by the hardware: a Pi 4/5 for roughly home and family-office links; a fanless x86 mini PC with 2.5 GbE for more (measure, see `docs/05-performance.md`).
- **Local-only by design:** works with no cloud account and no Internet dependency; updates can be delivered from a mirror or USB; dependencies are vendored. This fits users whose cloud and popular services are blocked or unreliable.
- **Localization:** UI and docs in English and Russian from the start.
- **Legal and certification requirements** (import, certification, data and software registries) vary by country and customer type. They are not covered here; check them with a local lawyer before selling hardware.
- **Validation:** a pilot with three real users for a month (milestone 11), not a research phase.

## Product shape: a self-hosted appliance
- A small device (or image) with a setup wizard and a local web UI, plus the CLI. One unit is a complete product; a second unit adds failover.
- **Offline-first:** no cloud service, account, license server, telemetry or update ping. Updates arrive as signed packages or images that can be installed from local media. Release artifacts should be mirrored in more than one place.
- **Hardware-agnostic:** one static Go binary for linux/arm64 and linux/amd64 (other architectures possible). Pick boards with a true gigabit NIC; some cheap boards have 100 Mbps ports.
- **Practical focus:** every feature maps to a case in `docs/07-use-cases.md`.
- **Regional rules** (import, certification, data rules) were not researched here. Check them locally before selling hardware.
- For contrast, one commercial free tier is reported to need an Internet check every 30 days to validate its license; our device must never need that.

## Evidence checked (Nov 2026)
- Demand signal: many tutorials show people hand-building keepalived (and HAProxy) on Raspberry Pis, including Pi-hole pairs with config sync. They do it by hand, which is the gap a guided tool could fill.
- Commercial list prices exist but target x86 VMs and appliances: Kemp publishes virtual LoadMaster licenses of roughly 1.4k to 3k USD per year (500 Mbps and 3 Gbps tiers). Kemp also offers a free tier capped at 20 Mbps; an older write-up says it had no clustering. None of this competes on a Raspberry Pi.
- Not verified: market size, willingness to pay for a home/small-office tool, and the claim that the on-prem segment is shrinking.

## Positioning
Not "a faster load balancer." It is **a guided, safe, HA pair for TCP/UDP services with a UI and CLI.** Wins on: setup wizard, validated changes with rollback, drain-and-upgrade workflow, plain-language status, built-in keepalived pairing.

## Prior art (checked Nov 2026; re-verify before claims)
- HAProxy-WI: web GUI managing HAProxy, Nginx and Keepalived, with config push to peers.
- HAProxy Cluster Manager: self-hosted web UI, Let's Encrypt, active-passive keepalived VIP.
- SKUDONET CE / RELIANOID: full ADC with web GUI (Perl); original Zevenet repos are archived.
- **Envoy**: general-purpose L4/L7 proxy (TCP and UDP proxying, SNI-based filter-chain matching, PROXY protocol). Config-heavy and aimed at service meshes and gateways; it has no VIP failover of its own and no SMB-oriented UI. A data-plane reference and possible backend, not a direct SMB competitor.
- **keepalived + IPVS (LVS)**: the classic kernel L4 HA stack (TCP and UDP). No UI; this is what ALOHA's L4 mode builds on. A possible backend and benchmark baseline.
- OPNsense / pfSense HAProxy plugins: GUI for TCP mode and SSL passthrough; OPNsense nginx plugin has stream (incl. UDP) and PROXY protocol support. Requires adopting a firewall platform.
- **HAProxy ALOHA** (commercial appliance): web UI, configuration wizard, active/standby and active/active HA, config sync, and UDP load balancing either via embedded LVS (kernel) or a custom UDP module. HAProxy Enterprise also has UDP support. This is the closest direct competitor in the "HA + UI + UDP" category; pricing not researched.
- Others (Kemp, Loadbalancer.org, F5): not researched here.

## Honest gaps and risks
- The "UI on top of HAProxy + keepalived" space already has several free options. Differentiation must be UX and safety, and must be validated with real users.
- No market-size or willingness-to-pay evidence has been gathered. Interview 10 target users before investing in the UI.
- Decided: own Go data plane behind a `DataPlane` interface (see ADR-001). Orchestrating HAProxy/IPVS stays possible later; revisit after the Milestone 6 benchmark and user interviews.
- UDP is NOT a gap by itself: ALOHA/Enterprise (commercial), nginx `stream` and IPVS all do it. A possible gap is only an affordable/open UDP+TCP HA product with SMB-friendly UX. Correction: an earlier draft said HAProxy lacked UDP; that holds at most for the community edition (unverified).
- IPVS NAT-mode UDP limits (from ALOHA docs): about 65k source ports per address and heavy connection-tracking load.
- Existing connections/flows drop on failover (no state replication in MVP).
- VRRP needs a shared L2 segment; not for public clouds.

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
4. **Do all flows come from the same client IP?** If yes, client-IP affinity keeps them on one backend.

| Protocol | MVP status | Notes |
|---|---|---|
| FTP passive (TCP control + TCP data) | Supported with setup | VIP in PASV reply, bounded passive range, affinity `client_ip`. Reference test case. |
| FTPS passive | Supported with setup | Same, no payload inspection |
| FTP active | Not supported | Server-initiated data connection |
| DNS (UDP + TCP fallback) | Supported | One service, two listeners |
| TCP control + UDP data, client-initiated, bounded ports (typical custom protocols) | Supported with setup | Same mechanism as FTP; proven by the mini-protocol test in milestone 7 |
| RTSP with RTP over TCP (interleaved) | Supported | Single TCP connection |
| RTSP/SIP with server-sent UDP media | Not supported in MVP | Server-initiated UDP; future IPVS/DSR |
| TFTP | Not supported in MVP | Server replies from a new port; needs port-aware handling |
(From protocol knowledge, not verified in this session; confirm with tests before promising support.)
