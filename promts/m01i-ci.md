# Milestone 1i-ci prompt: Linux CI via GitHub Actions (no hardware needed)

Run in parallel with 1k, on macOS dev machine. This closes the open Linux gate from milestone 1d without needing a Raspberry Pi. The CI runs on real Ubuntu runners, not Docker-on-macOS.

```text
Read AGENTS.md first. Goal: prove on every push that the code builds and tests pass on Linux (ubuntu-latest), cross-compiles for arm64, and a functional smoke test passes end-to-end. No production code changes; only CI/scripts/docs files.

The workflow is at .github/workflows/ci.yml and the smoke test is at scripts/smoke-test.sh. They already exist — verify, test, and adjust to match the real code.

Do:
1. Verify .github/workflows/ci.yml triggers on push and PR. It has four jobs:
   - lint: gofmt, go vet, golangci-lint
   - build: cross-compile CGO_ENABLED=0 for linux/amd64 and linux/arm64, upload artifacts
   - test: go test -race -timeout 5m ./...  (plus verbose proxy/balancer tests)
   - smoke: needs [build, test]; builds native, runs scripts/smoke-test.sh

2. Verify scripts/smoke-test.sh works against the real config and certs:
   - It starts two openssl s_server backends on :9443 and :9444
   - It starts ./bin/slb with config/dev.json --socket /tmp/slb-smoke.sock
   - It checks: TLS passthrough (backend cert CN), status --json valid, round-robin (both backends get traffic), human-readable status, clean shutdown (socket removed)
   - Run it locally in a Linux VM or Docker (golang:1.22-bookworm) to verify before pushing

3. Cross-compile check (the build job does this):
   - CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -o dist/slb-linux-amd64 ./cmd/slb
   - CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -o dist/slb-linux-arm64 ./cmd/slb
   - Both must succeed (static binaries, no CGO).

4. If gen_certs.sh or config/dev.json uses different paths than the smoke test expects, fix the smoke test to match the real paths. Do NOT change gen_certs.sh or dev.json.

5. Document in docs/benchmarks/1i-ci.md:
   - The runner OS (ubuntu-latest = Ubuntu 24.04)
   - The Go version (from go.mod)
   - The four jobs and what each verifies
   - The first green run URL

Constraints: standard library only (cobra in internal/cli only). No sudo in the SLB code (the smoke job installs openssl/curl/jq/netcat via apt, which is fine for the runner). If any step runs longer than 2 minutes, stop and report. List each CI job with its result (pass/fail).

This milestone is the 1i-ci row in PLANS.md. The physical Pi benchmark (1i-pi) is separate and runs when the board arrives.
```
