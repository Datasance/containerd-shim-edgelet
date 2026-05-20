#!/usr/bin/env bash
set -euo pipefail

echo "==> rust toolchain"
rustc --version
cargo --version
protoc --version

echo "==> lock + baseline checks"
cargo check --locked
cargo test --locked

echo "==> feature matrix"
cargo check --locked --features wasi-http,wasi-sockets,wasi-nn-stub
cargo check --locked --no-default-features

echo "==> linux target sanity"
cargo check --locked --target x86_64-unknown-linux-gnu

echo "==> dependency shape checks"
cargo tree --target x86_64-unknown-linux-gnu -i oci-spec
cargo tree --target x86_64-unknown-linux-gnu -i libcontainer
cargo tree --target x86_64-unknown-linux-gnu -i libseccomp

echo "==> smoke path command validation"
bash scripts/smoke-ctr-containerd-v2.sh --dry-run

echo "==> done"
