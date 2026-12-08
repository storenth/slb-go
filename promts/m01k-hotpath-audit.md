# Milestone 1k prompt: hot-path audit (read-only, no code changes)

One-shot prompt. Run before or alongside 2a. It also answers, from the real code, how idle and splice interact.

```text
Read AGENTS.md (rules "Copy path", "Hot path hygiene"), docs/02-linux-io.md and docs/05-performance.md first. Do NOT change production code. You may add benchmarks (_test.go files) and write docs/audit-hotpath.md.

The source code is readable at these raw URLs (GitHub's HTML pages may block bots, but raw URLs work):
  https://raw.githubusercontent.com/storenth/slb-go/fix/persistence-n-relative-conns/internal/proxy/proxy.go
  https://raw.githubusercontent.com/storenth/slb-go/fix/persistence-n-relative-conns/internal/state/state.go
  https://raw.githubusercontent.com/storenth/slb-go/fix/persistence-n-relative-conns/config/dev.json
Fetch and read them directly. Do not claim the code is unreadable.

Audit the connection hot path in internal/proxy and the status counters, then report in docs/audit-hotpath.md (short, with file:line references):
1. Copy path: which function copies bytes (confirm: copyWithIdle in proxy.go), which mode runs in production with default config (confirm: the user-space loop, NOT splice), whether io.Copy/splice is reachable with any VALID config (the validator rejects idle <= 0, so it is NOT reachable — confirm this from state.go), buffer size (32 KB), whether buffers are pooled, and how the shared last-activity time works across both directions.
2. Per connection: goroutines created, allocations (measure with `go test -bench -benchmem`), locks taken (list each mutex and what it protects), atomics, log calls and their level.
3. Per byte: syscalls per MiB moved in each direction (reason it from the code), any wrapping of net.Conn, any SetReadBuffer/SetWriteBuffer calls, deadline calls per read.
4. Selection and status: cost of backend selection and of the counters/status path; anything that scales with the number of connections.
5. Loopback benchmarks of the copy path moving 256 MiB through the proxy: report MB/s, allocations per op, and CPU time. Run in TWO environments:
   a. macOS (no splice available — baseline).
   b. linux/amd64 Docker container on macOS (e.g. `docker run --rm -v $PWD:/work -w /work golang:1.22-bookworm go test -bench=... ./internal/proxy/...`). This verifies whether the current io.Copy path actually calls splice(2) on Linux, and whether io.CopyN(dst, src, chunk) would preserve the splice fast path (the open question). Use strace if available: `strace -f -c -e trace=splice,read,write -p <pid>` during a transfer.
   Label both as development-machine numbers, not board results.
6. A ranked list (at most 8 items) of bottlenecks or risks with effort and expected gain, and a recommendation on whether the chunked-splice change (prompts/m01j-copy-path.md) is worth doing before the Pi gate.

Run gofmt, go vet and go test -race ./... once; if any command runs longer than 2 minutes, stop and report. List each command with its result.
```
