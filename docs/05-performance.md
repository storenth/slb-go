# 05 - Sizing and performance (small-business scale)

We target home and small-office setups with 2 to 4 self-hosted servers. Performance work means: know our limits, document them, avoid cheap mistakes. We do NOT chase line-rate packet forwarding (XDP/eBPF, DPDK, SmartNIC offload): not planned.

## Terms and scale
- **Client connection:** a TCP connection from a client to the SLB (or VIP).
- **Backend connection:** the TCP connection the SLB opens to the chosen backend.
- **Proxied connection = 2 TCP legs** (client leg + backend leg). Per client connection, not per backend.
- **Backends:** 1 to many per service. Each client connection goes to exactly one backend.
- **SLB nodes:** one (single-node product) or two (optional Active-Backup HA pair). Only the MASTER carries traffic.

Example: 3 backends, 1,000 clients connected = 2,000 TCP sockets on the MASTER (1,000 client legs + 1,000 backend legs).

## What grows with what
| Resource | Grows with |
|---|---|
| File descriptors | 2 per proxied connection (plus listeners, probes, control socket) |
| Memory | concurrent connections x socket buffers |
| Ephemeral ports | connections per (SLB source IP, backend IP, backend port) |
| Health-probe load | backends x probe frequency, on BOTH nodes (HA) |
| CPU | connection rate and packet rate; bulk throughput costs one user-space copy per byte today |

## Metrics we report
New connections per second, concurrent connections, throughput (Gbit/s), added latency p50/p99, CPU and memory at load, failover time. UDP (milestone 9): packets per second.

## Cheap speed-ups (rules, not projects)
- Copy path: user-space loop today; chunked splice (milestone 1j) is an option only if the Pi gate shows the loop is the bottleneck.
- No allocations or global locks in the accept/copy path; per-CPU or atomic counters, pooled buffers.
- Never call `SetReadBuffer` or `SetWriteBuffer`: setting a socket buffer size disables Linux's automatic TCP buffer tuning for that socket. Tune with sysctl instead.
- No per-connection logging above debug.
- Set `GOMEMLIMIT` in the systemd unit.
- UDP: batch reads and writes where it helps; size socket buffers.
- Kernel tuning (somaxconn, port range, buffers) and a high `LimitNOFILE`, via human-run scripts.

## Will the SLB keep up with the ISP link? (measured at milestone 1i-pi)
- Home and small-office links are typically 100 Mbps to 1 Gbps down, with lower upload. For internet-facing services the upload is usually the bottleneck, not the SLB.
- A one-armed SLB (one NIC) carries each byte of a bulk transfer once per direction. A gigabit port can in principle carry close to a gigabit of client traffic. Confirm with iperf3 through the SLB.
- TLS passthrough adds no crypto work on the SLB.
- Weak spots: Pi 3 and older, USB-attached NICs, very many tiny connections. Keep big LAN-to-LAN transfers (NAS backups) off the SLB path if they don't need balancing.
- Added latency on a LAN should be small; measure p50/p99 through the SLB.

## Test (milestone 1i-pi, on the real board)
Use wired gigabit on every machine; Wi-Fi invalidates the result.
- **Topology A (preferred, three machines):** client, SLB board, backend (`iperf3 -s`). Compare `iperf3 -c <backend>` with `iperf3 -c <SLB-ip>` using 1, 4 and 100 streams, plus reverse (`-R`).
- **Topology B (two machines):** put client AND backend on the other machine, only the SLB on the board. This is an ABSOLUTE test: the SLB path crosses the board's NIC in both directions. Do not use a direct baseline here (loopback looks artificially fast). Never run the client on the board itself against its own IP (bypasses the NIC).
- **Pass criteria:** at least 900 Mbit/s TCP payload in both directions on gigabit (practical max ~940); where a direct baseline exists, at least 90% of it; no CPU core pegged at 100% and `slb` under 50% of total CPU; record `slb` RSS and whole-system memory at 4 and 100 streams.

## Minimum hardware requirements (any ARM or amd64 board)
We develop and test on macOS and keep the code portable: no architecture-specific code, CI cross-builds linux/arm64 and linux/amd64. Any board is supported if it meets these minimums AND passes the qualification below.
- **CPU:** 64-bit ARM (arm64) or amd64, at least 4 cores. Cortex-A53 class is the floor and must pass the qualification; A55, A72, A76 give headroom. 32-bit ARM is not supported.
- **RAM:** 2 GB minimum, 4 GB recommended. No swap use under load. (4 GB is the sweet spot for a load balancer: the workload is I/O-bound, not memory-bound. 8 GB is wasted money.)
- **Ethernet:** a native 1 Gbit/s wired port negotiated at 1000 Mb/s full duplex. A USB network adapter is a risk and must prove itself. Wi-Fi is not acceptable for the data path.
- **Storage:** at least 8 GB of reliable storage (eMMC, NVMe or SSD preferred; a good SD card is acceptable if logs stay volatile). The SLB itself barely writes to disk.
- **OS:** Debian-based Linux for arm64/amd64 (Debian 12+, Raspberry Pi OS, Armbian) with a maintained kernel, systemd; `keepalived` available for the optional HA pair.
- **Power and cooling:** a power supply that avoids under-voltage and cooling that avoids thermal throttling during the soak test.

## Board qualification (run on every candidate board)
1. Run `scripts/board-info.sh` and keep the output (flags arch, cores, RAM, link speed, USB NIC, swap, temperature).
2. Throughput: topology A or B, 1, 4 and 100 streams, both directions: at least 900 Mbit/s TCP payload, and the CPU criteria.
3. Connection rate: many short connections for 60 seconds; record connections per second and `slb` CPU.
4. Soak: 30 minutes at ~80% of line rate. No thermal throttling, no under-voltage, no `slb` RSS growth, no swap, no packet drops in `ip -s link`.
5. Record the result in `docs/benchmarks/<board>.md`: model, CPU, RAM, NIC and bus, kernel, OS, all numbers. A board is "supported" only with such a file.

## Reference hardware
- **Raspberry Pi 5 4 GB with NVMe** (reference choice): best documentation, Debian-based OS, single gigabit port is enough behind a router, NVMe avoids SD-card wear.
- **NanoPi R28S** (RK3528A, 4x Cortex-A53, two gigabit ports, 1 GB RAM): fails the RAM requirement and has a weak CPU; dual ports only matter for an inline-router topology, which is a different product. Rejected.
- **NanoPi R76S** (RK3576, up to 16 GB, dual 2.5 GbE): a stronger alternative; vendor images and kernel support need checking.
- **x86-64 mini PC** (e.g. Intel N100): always an option, since we build for amd64 too. Often cheaper than a Pi 5 in some regions and dramatically more powerful.

Measure on the chosen board and on an amd64 machine. The practical target is to saturate the board's NIC (or the home uplink) with CPU headroom, and to report idle and loaded memory.

## Where the time goes: kernel or user space?
Three different costs; only the middle one is a real choice here.
| Cost | What it is | Where we do it | Why |
|---|---|---|---|
| Mapping a client to a backend | a hash over 2 to 4 backends plus a pin-table lookup, once per connection | user space | tens to hundreds of nanoseconds; kernel-level mapping (IPVS, eBPF) only pays off at hundreds of thousands of packets per second |
| Moving bytes | read/write loop (user space) or `splice` (bytes stay in the kernel) | user-space loop today | at 1 Gbit/s that is about 125 MB/s per direction; expected to be fine on a Pi 5, confirm by measurement |
| Handling packets | XDP/eBPF, IPVS | not used | different architecture, not planned |

**Copy path A/B decision (milestone 1j):** adopt chunked splice only if BOTH conditions hold:
1. Throughput falls below 900 Mbit/s, AND
2. `slb` process exceeds 70% of total CPU at that throughput.

If throughput is fine at 940 Mbit/s and CPU is 40%, splice won't help — the NIC is the ceiling and you'd be adding complexity for no user-visible gain. The simpler user-space loop stays unless there's a real throughput shortfall.

## Data-center practice, and what applies to SLB
- **Two tiers.** Large operators split L4 packet-level balancers (Maglev: ECMP spread, consistent hashing, connection tracking, kernel bypass/XDP/IPVS, direct server return) from L7/TCP proxies (HAProxy, Envoy, nginx: user space, event loop or worker-per-core, `SO_REUSEPORT`, `splice`).
- **SLB is a proxy-tier design on purpose:** retry on another backend, drain, SNI routing, and no backend network changes all need connection-level control. We adopt what applies at 1 Gbit/s: consistent hashing (planned), no global locks or per-byte allocations on the hot path, pooled buffers, default autotuned socket buffers, NIC offloads left on, `GOMEMLIMIT`, and measurement before optimizing. We do NOT adopt kernel bypass, DSR, or ECMP: they need router or backend changes and pay off only at much higher rates.

## Why Go and not C
The user-space copy is not a language property: C would also read and write (or splice) between the two connections. The difference would be lower per-connection memory (no goroutine stacks, no GC), which only matters at far higher connection counts than a 2-4 server office. The costs are real: memory-safety risk in internet-facing parsing code (the ClientHello parser), slower development, harder cross-compilation. If rates beyond gigabit ever matter, the right move is an in-kernel data plane (IPVS or eBPF, where the small BPF part is C) behind the `DataPlane` interface, not a C rewrite of the proxy. Rust is the memory-safe alternative if native code is ever needed.

## Measurement (kept simple; first run in milestone 1i-pi)
- Compare against HAProxy on the same hardware as a sanity baseline; HAProxy is NOT a runtime dependency.
- Correctness tests may use VMs, containers or network namespaces. Throughput numbers should come from real hardware with a separate load-generator machine; virtual NICs distort results.
- Record kernel, NIC, Go version, sysctls and commands; store reports in `docs/benchmarks/`.
- Output: a short "tested capacity" table for the README (concurrent connections and Gbit/s on a stated machine).

## Not planned
XDP/eBPF fast path, DPDK, SmartNIC/hardware offload, IPVS/Envoy/HAProxy data planes. Revisit only if real users report that the Go proxy is their bottleneck.
