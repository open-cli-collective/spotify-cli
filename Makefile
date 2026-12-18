BINARY := sptfy
GOFLAGS ?= -tags=keyring_nopassage
export GOFLAGS

VERSION := $(shell git describe --tags --always --dirty 2>/dev/null || echo dev)
COMMIT := $(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)
DATE := $(shell date -u '+%Y-%m-%dT%H:%M:%SZ')
LDFLAGS := -ldflags "-s -w \
	-X github.com/open-cli-collective/spotify-cli/internal/version.Version=$(VERSION) \
	-X github.com/open-cli-collective/spotify-cli/internal/version.Commit=$(COMMIT) \
	-X github.com/open-cli-collective/spotify-cli/internal/version.Date=$(DATE)"

.PHONY: build test test-cover test-no1password test-static-smoke test-live-smoke live-smoke lint fmt tidy deps check install snapshot package-render-check release clean

# sign-local(path,binary): on macOS outside CI, sign a local build with the
# developer's Apple Development certificate under the release identifier, so
# Keychain access by the binary itself keeps its grant across rebuilds.
# Skipped silently in CI, off macOS, or with LOCAL_CODESIGN=0; warns and keeps
# the build with no certificate or when codesign fails; fails on a missing
# binary. LOCAL_CODESIGN_IDENTITY picks a certificate by name or SHA-1.
# A signed build inherits earlier Keychain grants: build unreviewed code with
# `go build` and only the keyring tags the repo guide names, never flags taken
# from that branch's Makefile, which may also ignore LOCAL_CODESIGN=0.
# See cli-common docs/distribution.md.
define sign-local
@[ -f "$(1)" ] || { echo "error: $(1) not found; fix the path passed to sign-local" >&2; exit 1; }; \
if [ "$$(uname -s)" = Darwin ] && [ -z "$${CI:-}" ] && [ "$${LOCAL_CODESIGN:-1}" != 0 ]; then \
	id="$${LOCAL_CODESIGN_IDENTITY:-$$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development: /{print $$2; exit}')}"; \
	if [ -z "$$id" ]; then echo "note: $(2) left ad-hoc signed (no Apple Development certificate)" >&2; \
	elif out=$$(codesign --force --timestamp=none --sign "$$id" --identifier "org.open-cli-collective.$(2)" "$(1)" 2>&1); then echo "signed $(2) as org.open-cli-collective.$(2)"; \
	else printf 'warning: could not sign %s, so macOS will ask for Keychain access again:\n%s\n' "$(2)" "$$out" >&2; fi; \
fi
endef

build:
	go build $(LDFLAGS) -o bin/$(BINARY) ./cmd/sptfy
	$(call sign-local,bin/$(BINARY),$(BINARY))

test:
	go test ./...

test-cover:
	go test -coverprofile=coverage.out ./...

test-no1password:
	GOFLAGS=-tags=keyring_no1password,keyring_nopassage go test ./...

test-static-smoke:
	CGO_ENABLED=0 go test ./internal/... ./cmd/... -count=1

live-smoke:
	./scripts/live-smoke.sh

test-live-smoke:
	./scripts/live-smoke-test.sh
	go test -tags=keyring_nopassage,spotify_live ./internal/client ./internal/credentials -run '^$$'

lint:
	golangci-lint run

fmt:
	gofmt -w $$(find . -name '*.go' -not -path './vendor/*')

tidy:
	go mod tidy
	git diff --exit-code go.mod go.sum

deps:
	go mod download
	go mod verify

check: tidy fmt lint test test-no1password test-static-smoke test-live-smoke build

install:
	go install ./cmd/sptfy
	$(call sign-local,$$(go list -f '{{.Target}}' ./cmd/sptfy),sptfy)

snapshot:
	goreleaser release --snapshot --clean --skip=publish
	scripts/verify-package-render.sh

package-render-check:
	scripts/verify-package-render.sh

release:
ifneq ($(CONFIRM_RELEASE),1)
	@echo "make release publishes a live release; this is CI-only." >&2
	@echo "Re-run with CONFIRM_RELEASE=1 if you really mean to publish locally." >&2
	@exit 1
endif
	goreleaser release --clean

clean:
	rm -rf bin/ dist/ coverage.out
