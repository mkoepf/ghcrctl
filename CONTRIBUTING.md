# Contributing to ghcrctl

## Development Setup

```bash
git clone https://github.com/mkoepf/ghcrctl.git
cd ghcrctl
go build -o ghcrctl .
git config core.hooksPath .githooks
```

Requires the Go version from `go.mod`. With `GOTOOLCHAIN=auto` (the default), the `go` command downloads it.

The last command enables the `pre-push` hook. It runs all CI checks locally before every push (see [Code Quality Requirements](#code-quality-requirements)).

## Development Guideline

Always include meaningful tests with your change.

That's really it.

## Running Tests

```bash
# All tests
go test ./...

# With coverage
go test ./... -cover
```

### Integration Tests

Integration tests run against real GHCR images and require `GITHUB_TOKEN`:

```bash
export GITHUB_TOKEN=ghp_...
go test ./... -run Integration
```

Without a token, integration tests are skipped locally but must run in CI.

### Mutating Tests

Tests that modify GHCR state (tag add, delete) are in `*_mutating_test.go` files:

```bash
go test ./... -tags mutating
```

## Code Quality Requirements

Before submitting:

- `gofmt` - Code must be formatted
- `go vet` - No suspicious constructs
- `gosec` - No security issues
- `govulncheck` - No known vulnerabilities
- `trivy` - No filesystem vulnerabilities
- All tests pass with no skips

`scripts/code_quality.sh` runs the same checks as `.github/workflows/ci.yml` on your OS. The `pre-push` hook calls it:

```bash
# Full quality checks (format, vet, build, tests, mutating tests, security scans)
./scripts/code_quality.sh

# Skip the mutating tests, which push to ghcr.io (CI still runs them)
SKIP_MUTATING=1 ./scripts/code_quality.sh

# The pre-push hook skips the mutating tests by default; include them with
SKIP_MUTATING=0 git push
```

In CI, all jobs that run mutating tests share the concurrency group `ghcr-mutating-tests` with `queue: max`. That includes the weekly ephemeral package cleanup. They never run in parallel across branches, and waiting jobs are not cancelled.

- `GITHUB_TOKEN` falls back to `gh auth token`.
- `govulncheck`, `gosec` and `gocovmerge` run via `go run`, no install needed.
- Trivy uses a `trivy` binary, a usable Docker daemon or rootless Podman, in that order.
- The macOS and Windows legs of the CI matrix only run in CI.

## Commit Messages

- Use concise, descriptive messages
- Focus on the "why" when helpful

## Pull Requests

1. Fork the repository
2. Create a feature branch from `main`
3. Make your changes
4. Ensure the pipeline passes (the `pre-push` hook runs `./scripts/code_quality.sh` locally)
5. Submit a PR with a clear description of the changes

## Reporting Issues

Open an issue at https://github.com/mkoepf/ghcrctl/issues with:

- What you expected to happen
- What actually happened
- Steps to reproduce
- ghcrctl version (`ghcrctl --version`)
