#!/usr/bin/env bash
#
# code_quality.sh - Run the checks of .github/workflows/ci.yml locally
#
# Mirrors the CI jobs "Code Quality", "Build", "Test", "Mutating Tests" and
# "Security Scan" on the current OS. Used by the pre-push hook in .githooks/.
#
# Not covered locally: the macOS/Windows matrix legs of CI, coverage upload
# and the coverage badge.
#
# Environment:
#   GITHUB_TOKEN   Token for integration tests. Falls back to `gh auth token`.
#   SKIP_MUTATING  Set to 1 to skip the mutating tests (they push to ghcr.io).

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

cd "$(git rev-parse --show-toplevel)"

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

step() { echo -e "${BLUE}[$1/7] $2${NC}"; }
ok() { echo -e "${GREEN}✓ $1${NC}"; echo ""; }
fail() { echo -e "${RED}✗ $1${NC}"; exit 1; }

# The CI uses the Go version from GO_VERSION in ci.yml; go.mod pins the same
# version, so GOTOOLCHAIN=auto makes the local go command use it as well.
export GOTOOLCHAIN=auto
CI_GO_VERSION=$(sed -n "s/^  GO_VERSION: '\(.*\)'$/\1/p" .github/workflows/ci.yml)
LOCAL_GO_VERSION=$(go env GOVERSION)
if [ "go${CI_GO_VERSION}" != "${LOCAL_GO_VERSION}" ]; then
    fail "Go version mismatch: CI uses ${CI_GO_VERSION}, local toolchain is ${LOCAL_GO_VERSION}. Align go.mod and ci.yml."
fi

if [ -z "${GITHUB_TOKEN:-}" ] && command -v gh > /dev/null 2>&1; then
    GITHUB_TOKEN=$(gh auth token 2> /dev/null || true)
    export GITHUB_TOKEN
fi
if [ -z "${GITHUB_TOKEN:-}" ]; then
    fail "GITHUB_TOKEN not set and 'gh auth token' unavailable. Integration tests cannot run."
fi

# run_go_test <label> <output-file> <go test args...>
# Fails on test failures and, like CI, on skipped tests.
run_go_test() {
    local label=$1 output=$2
    shift 2
    if ! go test -json "$@" ./... > "$output" 2>&1; then
        go run gotest.tools/gotestsum@latest --raw-command --format testname -- cat "$output" || cat "$output"
        fail "${label} failed"
    fi
    if grep -q '"Action":"skip"' "$output"; then
        grep '"Action":"skip"' "$output" | grep -o '"Test":"[^"]*"' | sort -u
        fail "${label}: tests were SKIPPED"
    fi
}

###########################################
# 1. Code Quality: gofmt + go vet
###########################################
step 1 "Checking formatting (gofmt -s) and running go vet..."
UNFORMATTED=$(gofmt -s -l .)
if [ -n "$UNFORMATTED" ]; then
    echo "$UNFORMATTED"
    echo -e "${YELLOW}Run: gofmt -s -w .${NC}"
    fail "Files are not formatted"
fi
go vet ./... || fail "go vet found issues"
ok "gofmt and go vet passed"

###########################################
# 2. Build
###########################################
step 2 "Building binary..."
go build -o "$TMP_DIR/ghcrctl" . || fail "Build failed"
"$TMP_DIR/ghcrctl" --help > /dev/null || fail "Binary verification failed"
ok "Build and binary verification passed"

###########################################
# 3. Tests with race detection
###########################################
step 3 "Running tests with race and skip detection..."
run_go_test "Tests" "$TMP_DIR/test.json" -race \
    -coverprofile=coverage.out -covermode=atomic -coverpkg=./...
ok "All tests passed"

###########################################
# 4. Mutating tests (without race detection)
###########################################
# -race is omitted due to race conditions in oras-go library's HTTP/2
# handling during push operations (test setup code only).
if [ "${SKIP_MUTATING:-0}" = "1" ]; then
    step 4 "Skipping mutating tests (SKIP_MUTATING=1)"
    echo -e "${YELLOW}⚠ CI will still run them${NC}"
    echo ""
else
    step 4 "Running mutating tests with skip detection..."
    run_go_test "Mutating tests" "$TMP_DIR/test-mutating.json" -tags=mutating \
        -coverprofile=coverage-mutating.out -covermode=atomic -coverpkg=./...
    go run github.com/wadey/gocovmerge@latest coverage.out coverage-mutating.out > coverage-merged.out
    mv coverage-merged.out coverage.out
    rm -f coverage-mutating.out
    ok "All mutating tests passed"
fi

###########################################
# 5. govulncheck + gosec
###########################################
step 5 "Running govulncheck and gosec..."
go run golang.org/x/vuln/cmd/govulncheck@latest ./... || fail "govulncheck found vulnerabilities"
go run github.com/securego/gosec/v2/cmd/gosec@latest -quiet ./... || fail "gosec found issues"
ok "govulncheck and gosec passed"

###########################################
# 6. Trivy filesystem scan (same flags as CI)
###########################################
step 6 "Running Trivy filesystem scan..."
# Trivy needs a trivy binary, a usable docker daemon or rootless podman.
TRIVY_ARGS=(fs --scanners vuln,misconfig,secret --exit-code 1 --ignore-unfixed --skip-dirs .claude .)
if command -v trivy > /dev/null 2>&1; then
    TRIVY=(trivy)
elif command -v docker > /dev/null 2>&1 && docker info > /dev/null 2>&1; then
    TRIVY=(docker run --rm -v "$PWD:/src:ro" -w /src docker.io/aquasec/trivy:latest)
elif command -v podman > /dev/null 2>&1; then
    TRIVY=(podman run --rm -v "$PWD:/src:ro,Z" -w /src docker.io/aquasec/trivy:latest)
else
    fail "Trivy not available. Install trivy, a usable docker or podman."
fi
"${TRIVY[@]}" "${TRIVY_ARGS[@]}" || fail "Trivy failed (findings or runner error, see output above)"
ok "Trivy passed"

###########################################
# 7. Coverage report (informational only)
###########################################
step 7 "Reporting test coverage (informational)..."
COVERAGE=$(go tool cover -func=coverage.out | grep total | awk '{print $3}')
echo -e "Total coverage: ${YELLOW}${COVERAGE}${NC}"
echo ""

echo -e "${GREEN}✓ All CI checks passed locally.${NC}"
