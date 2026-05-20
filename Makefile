CI_IMAGE ?= edgelet-shim-ci
BIN ?= containerd-shim-edgelet-wasm-v2
PACKAGE ?= containerd-shim-edgelet-wasm
TARGETS ?= x86_64-unknown-linux-musl aarch64-unknown-linux-musl riscv64gc-unknown-linux-musl x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu riscv64gc-unknown-linux-gnu

.PHONY: ci-pr build build-cross-% build-all-targets test test-unit test-feature-matrix test-integration-containerd smoke-dry smoke-ctr-dry smoke-local dist release-check clean-dist setup-linux setup-lima lima-smoke lima-clean
ci-pr:
	docker build -f Dockerfile.ci -t $(CI_IMAGE) .
	docker run --rm -v "$$(pwd):/work" -w /work $(CI_IMAGE) bash scripts/ci-pr-check.sh

build:
	cargo build --locked --release -p $(PACKAGE) --bin $(BIN)

build-cross-%:
	cross build --locked --release --target $* -p $(PACKAGE) --bin $(BIN)

build-all-targets:
	@for target in $(TARGETS); do \
		$(MAKE) build-cross-$$target; \
	done

test: test-unit test-feature-matrix

test-unit:
	cargo test --locked

test-feature-matrix:
	cargo check --locked --features wasi-http,wasi-sockets,wasi-nn-stub
	cargo check --locked --no-default-features

test-integration-containerd:
	bash scripts/test-containerd-integration.sh

smoke-dry:
	bash scripts/smoke-ctr-containerd-v2.sh --dry-run

smoke-ctr-dry:
	$(MAKE) smoke-dry

smoke-local:
	bash scripts/test-containerd-integration.sh

dist:
	bash scripts/dist-local.sh

release-check:
	bash scripts/release-check.sh

clean-dist:
	rm -rf dist

setup-linux:
	bash scripts/setup-linux.sh

setup-lima:
	bash scripts/lima-up.sh

lima-smoke:
	bash scripts/lima-smoke.sh

lima-clean:
	bash scripts/lima-down.sh
