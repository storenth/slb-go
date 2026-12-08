# Milestone 1k prompt: hot-path audit (read-only, no code changes)

One-shot prompt. Run before or alongside 2a. It also answers, from the real code, how idle and splice interact.

```text
Read AGENTS.md (rules "Copy path", "Hot path hygiene"), docs/02-linux-io.md and docs/05-performance.md first. Do NOT change production code. You may add benchmarks (_test.go files) and write docs/audit-hotpath.md.

Audit the connection hot path in internal/proxy and the status counters, then report in docs/audit-hotpath.md (short, with file:line references):
1. Copy path: which function copies bytes, which mode runs in production with default config, whether io.Copy/splice is reachable with any VALID config (the validator rejects idle <= 0), buffer size, whether buffers are pooled, and how the shared last-activity time works across both directions.
2. Per connection: goroutines created, allocations (measure with `go test -bench -benchmem`), locks taken (list each mutex and what it protects), atomics, log calls and their level.
3. Per byte: syscalls per MiB moved in each direction (reason it from the code), any wrapping of net.Conn, any SetReadBuffer/SetWriteBuffer calls, deadline calls per read.
4. Selection and status: cost of backend selection and of the counters/status path; anything that scales with the number of connections.
5. A loopback benchmark (go test -bench) of the copy path moving 256 MiB through the proxy: report MB/s, allocations per op, and CPU time. Label it as a development-machine number, not a board result.
6. A ranked list (at most 8 items) of bottlenecks or risks with effort and expected gain, and a recommendation on whether the chunked-splice change (prompts/m01j-copy-path.md) is worth doing before the Pi gate.

Run gofmt, go vet and go test -race ./... once; if any command runs longer than 2 minutes, stop and report. List each command with its result.
```
