# Milestone 1j prompt (optional): chunked splice with idle enforcement, A/B switch

Run only if the Pi gate (milestone 1i) shows the user-space copy loop is the bottleneck, or if you want the comparison data. Keep it as is.

```text
Read AGENTS.md (rule "Copy path") and docs/02-linux-io.md (section "Idle timeout and the copy path") first.

Task: Milestone 1j only. Add a splice-based copy path that still enforces idle, selectable for A/B testing. Do not remove the existing user-space loop.

Do:
1. On Linux, implement chunked splice: loop `io.CopyN(dst, src, chunk)` between plain *net.TCPConn values (chunk about 1 MiB), calling `src.SetReadDeadline(now+idle)` before each chunk. A timeout with zero bytes copied is a candidate idle; check the shared last-activity time of BOTH directions before closing (a one-way download must not be closed). Bytes copied in a chunk, even on a timeout, count as activity: refresh the shared activity time and continue.
2. Shared activity time must be updated by both paths on every byte moved in either direction.
3. Selection: environment variable SLB_COPY_MODE=userspace|splice|auto (diagnostic, not a config key). Default `userspace` until the benchmark decides. On non-Linux, `splice` falls back to userspace.
4. Tests: byte-exact integrity (SHA-256 of 64 MiB through the proxy with random stalls shorter and longer than idle, in both copy modes); the 1h idle tests pass in both modes (silent connection closed within about 2x idle, steady traffic stays open, one-way traffic resets the timer, no goroutine leaks); a Linux-only test that checks the splice syscall is actually used (for example by comparing /proc/self/io or syscall counters, or document why not).
5. Add `go test -bench` benchmarks for both modes over loopback, and update docs/05 with how to run the A/B test on the board.

Constraints: standard library only, no sudo. Run targeted tests first (go test -race ./internal/proxy/...), then go test -race ./... once, plus gofmt and go vet. If any command runs longer than 2 minutes, stop and report. List each command with its result.
```
