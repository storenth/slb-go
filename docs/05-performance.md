# 05 - Sizing and performance (small-business scale)

We target small and mid-size on-prem setups. Performance work means: know our limits, document them, avoid cheap mistakes. We do NOT chase line-rate packet forwarding (XDP/eBPF, DPDK, SmartNIC offload): not planned.

## Terms and scale (avoid confusion)
- **Client connection:** a TCP connection from a client to the VIP.
- **Backend connection:** the TCP connection the SLB opens to the chosen backend for that client connection.
- **Proxied connection = 2 TCP legs** (client leg + backend leg). This is per client connection, NOT per backend server.
- **Backends (real servers):** any number per service, 1 to many (PCs, VMs, containers). We never assume a count. Each client connection is sent to exactly one backend.
- **SLB nodes:** exactly two (Active-Backup HA pair). Only the MASTER carries traffic.

Example: 3 backends, 1,000 clients connected = 2,000 TCP sockets on the MASTER (1,000 client legs + 1,000 backend legs), spread over the 3 backends.

## What grows with what
| Resource | Grows with |
|---|---|
| File descriptors | 2 per proxied connection (plus listeners, health probes, control socket) |
| Memory | concurrent connections x socket buffers |
| Ephemeral ports | connections per (SLB source IP, backend IP, backend port); more backends or backend ports means more headroom |
| Health-probe load | number of backends x probe frequency, on BOTH nodes |
| CPU | connection rate and packet rate; bulk throughput costs one user-space copy per byte today (cheap with `splice`, not used yet) |

## Metrics we report
New connections per second, concurrent connections, throughput (Gbit/s), added latency p50/p99, CPU and memory at load, failover time. UDP (milestone 7): packets per second.

## Cheap speed-ups (rules, not projects)
- Copy path: user-space loop today; chunked splice is an option only if the gate benchmark shows the loop is the bottleneck (AGENTS.md rule).
- No allocations or global locks in the accept/copy path; per-CPU or atomic counters.
- UDP: batch reads and writes where it helps, and size socket buffers.
- Kernel tuning (somaxconn, port range, buffers) and a high `LimitNOFILE`, via human-run scripts.

## Will the SLB keep up with the ISP link? (to be measured on a Pi, milestone 1i)
- Home and family-office links are typically 100 Mbps to 1 Gbps down, with a much lower upload. For internet-facing services the upload is usually the bottleneck, not the SLB.
- A one-armed SLB (one NIC) carries each byte of a bulk transfer once per direction (in from the backend, out to the client), so a gigabit port can in principle carry close to a gigabit of client traffic. Confirm with iperf3 through the SLB.
- Weak spots: Pi 3 and older, USB-attached NICs, very many tiny connections or small packets. TLS passthrough adds no crypto work.
- Keep big LAN-to-LAN transfers (for example NAS backups) off the SLB path if they do not need balancing.
- Added latency on a LAN should be small; measure p50/p99 through the SLB.

## Can the SLB keep up with the ISP line speed? (question to answer by measurement)
Not measured yet. Reasoning, to be checked:
- Only traffic to your self-hosted services passes through the SLB, not general browsing. For clients downloading from your server, the limit is your ISP's UPLOAD speed, usually lower than the download speed.
- TLS passthrough costs no encryption work on the SLB; bytes are copied once through user space today (with chunked `splice` they could stay in the kernel). Throughput is then limited by the NIC and CPU copying, so large flows should be cheap. Many small connections are limited by connection rate (CPU), not Mbps.
- One NIC is enough: the SLB's port carries each byte in and out, but gigabit Ethernet is full duplex. Use a wired, true gigabit port (Pi 4/5 yes; some boards have 100 Mbps). Avoid Wi-Fi.
- Test (milestone 1i, on the real device). Use wired gigabit on every machine; Wi-Fi invalidates the result.
  - **Topology A (preferred, three machines):** client, SLB board, backend (`iperf3 -s`). Compare `iperf3 -c <backend>` with `iperf3 -c <SLB-ip>` using 1, 4 and 100 streams, plus the reverse direction (`-R`).
  - **Topology B (two machines):** put the client AND the backend on the other machine and run only the SLB on the board. This is an ABSOLUTE test: the SLB path crosses the board's NIC in both directions. Do not use a direct baseline here, because client and backend on one host would go through loopback and look artificially fast. Never run the client on the board itself against its own IP: that also bypasses the NIC.
  - **Pass criteria:** at least 900 Mbit/s of TCP payload in both directions on gigabit (the practical maximum is about 940); where a direct baseline exists, at least 90% of it; no CPU core pegged at 100% and `slb` using under 50% of total CPU; record `slb` RSS and whole-system memory at 4 and 100 streams.

## Minimum hardware requirements (any ARM board)
We develop and test on macOS and keep the code portable: no architecture-specific code, CI cross-builds linux/arm64 and linux/amd64. Any ARM device is supported if it meets these minimums AND passes the qualification below.
- **CPU:** 64-bit ARM (arm64), at least 4 cores. Cortex-A53 class is the floor and must pass the qualification; A55, A72, A76 class gives headroom. 32-bit ARM is not supported.
- **RAM:** 2 GB minimum, 4 GB recommended (confirm with the qualification's memory numbers); no swap use under load.
- **Ethernet:** a native 1 Gbit/s wired port negotiated at 1000 Mb/s full duplex. A USB network adapter is a risk and must prove itself in the qualification. Wi-Fi is not acceptable for the data path.
- **Storage:** at least 8 GB of reliable storage (eMMC, NVMe or SSD preferred; a good SD card is acceptable if logs stay volatile). The SLB itself barely writes to disk.
- **OS:** Debian-based Linux for arm64 (Debian 12 or newer, Raspberry Pi OS, Armbian) with a maintained kernel (Debian 12 ships 6.1), systemd; `keepalived` available for the optional HA pair.
- **Power and cooling:** a power supply that avoids under-voltage and cooling that avoids thermal throttling during the soak test.

## Board qualification (run on every candidate board)
1. Run `scripts/board-info.sh` and keep the output (it flags arch, cores, RAM, link speed, USB NIC, swap, temperature).
2. Throughput: topology A or B below, 1, 4 and 100 streams, both directions: at least 900 Mbit/s of TCP payload, and the CPU criteria below.
3. Connection rate: many short connections for 60 seconds; record connections per second and `slb` CPU.
4. Soak: 30 minutes at about 80% of line rate. No thermal throttling (temperature, `vcgencmd get_throttled` where available, `dmesg`), no under-voltage, no growth of `slb` RSS, no swap, no packet drops in `ip -s link`.
5. Record the result in `docs/benchmarks/<board>.md`: model, CPU, RAM, NIC and bus, kernel, OS, and all numbers. A board is "supported" only with such a file.

## Where the time goes: kernel or user space?
Three different costs; only the middle one is a real choice here.
| Cost | What it is | Where we do it | Why |
|---|---|---|---|
| Mapping a client to a backend | a hash over 2 to 4 backends plus a pin-table lookup, once per connection | user space | tens to hundreds of nanoseconds; kernel-level mapping (IPVS, eBPF) only pays off at hundreds of thousands of packets per second |
| Moving bytes | read/write loop (user space) or `splice` (bytes stay in the kernel) | user-space loop today | at 1 Gbit/s that is about 125 MB/s per direction, roughly 8,000 syscalls per second with 32 KiB chunks (estimates); expected to be fine on a Pi 5, confirm by measurement |
| Handling packets | XDP/eBPF, IPVS | not used | different architecture, not planned |
Decide the copy path with an A/B run on the real board (same test, user-space loop vs chunked splice): adopt splice only if the loop exceeds the CPU criteria below (the `slb` process above 50% of total CPU at about 900 Mbit/s) or loses throughput. Otherwise keep the simpler loop.

## Data-center practice, and what applies to SLB
- **Two tiers.** Large operators split L4 packet-level balancers from L7/TCP proxies. Google's Maglev is an example of the first: routers spread packets across balancer machines with ECMP, and each machine maps packets to services and endpoints using consistent hashing and connection tracking. Such balancers do not terminate TCP, usually let replies bypass them (direct server return) or encapsulate packets, and use kernel bypass or in-kernel hooks (DPDK-style packet I/O, XDP, IPVS) to cut per-packet cost. They scale out by adding machines.
- **Proxy tiers** (HAProxy, Envoy, nginx) stay in user space with an event loop or one worker per core, avoid shared locks on the hot path, use `SO_REUSEPORT`, NIC offloads, tuned buffers, and `splice` where possible.
- **SLB is a proxy-tier design on purpose:** retry on another backend, drain, SNI routing and no backend network changes all need connection-level control. We adopt what applies at 1 Gbit/s: consistent hashing (planned), no global locks or per-byte allocations on the hot path, pooled buffers, default autotuned socket buffers, NIC offloads left on, `GOMEMLIMIT` in the service unit, and measurement before optimizing. We do not adopt kernel bypass, direct server return or ECMP: they need router or backend changes and pay off only at much higher rates.

## Why Go and not C
The user-space copy is not a language property: C would also read and write (or splice) between the two connections. The difference would be lower per-connection memory (no goroutine stacks, no GC), which only matters at far higher connection counts than a 2 to 4 server office. The costs are real: memory-safety risk in internet-facing parsing code (the ClientHello parser), slower development, harder cross-compilation. If rates beyond gigabit ever matter, the right move is an in-kernel data plane (IPVS or an eBPF program, where the small BPF part is C) behind the `DataPlane` interface, not a C rewrite of the proxy. Rust is the memory-safe alternative if native code is ever needed. Revisit only on measured evidence.

## Reference hardware
The minimum requirements and the qualification test are above. Candidates checked: Raspberry Pi 5 4 GB (reference choice: best documentation, Debian-based OS, single gigabit port is enough behind a router). NanoPi R28S (RK3528A, 4x Cortex-A53, two gigabit ports, **1 GB RAM**) fails the RAM requirement and has a weak CPU; its dual ports only matter for an inline-router topology, which is a different product. NanoPi R76S (RK3576, up to 16 GB, dual 2.5 GbE) is a stronger alternative; vendor images and kernel support need checking. An x86-64 mini PC is always an option, since we build for amd64 too.
Measure on the chosen board and on an amd64 machine. The practical target is to saturate the board's NIC (or the home uplink) with CPU headroom, and to report idle and loaded memory.

## Measurement (kept simple; first run in milestone 1i)
- Compare against HAProxy on the same hardware as a sanity baseline; HAProxy is NOT a runtime dependency.
- Correctness tests may use VMs, containers or network namespaces. Throughput numbers should come from real hardware with a separate load-generator machine; virtual NICs distort results.
- Record kernel, NIC, Go version, sysctls and commands; store reports in `docs/benchmarks/`.
- Output: a short "tested capacity" table for the README (e.g. concurrent connections and Gbit/s on a stated machine), so users can size their setup.

## Not planned
XDP/eBPF fast path, DPDK, SmartNIC/hardware offload, IPVS/Envoy/HAProxy data planes. Revisit only if real users report that the Go proxy is their bottleneck.
