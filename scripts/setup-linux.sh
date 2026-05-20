#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "setup-linux.sh supports Linux hosts only." >&2
  exit 1
fi

need_sudo() {
  if [[ "${EUID}" -eq 0 ]]; then
    echo ""
  elif command -v sudo >/dev/null 2>&1; then
    echo "sudo"
  else
    echo "sudo is required for package installation" >&2
    exit 1
  fi
}

SUDO="$(need_sudo)"

if command -v apt-get >/dev/null 2>&1; then
  ${SUDO} apt-get update
  ${SUDO} apt-get install -y --no-install-recommends \
    ca-certificates curl git build-essential pkg-config \
    protobuf-compiler libseccomp-dev libssl-dev clang cmake musl-tools \
    containerd curl
elif command -v dnf >/dev/null 2>&1; then
  ${SUDO} dnf install -y \
    ca-certificates curl git gcc gcc-c++ make pkgconf-pkg-config \
    protobuf-compiler libseccomp-devel openssl-devel clang cmake \
    containerd
else
  echo "unsupported distro: expected apt-get or dnf" >&2
  exit 1
fi

if ! command -v rustup >/dev/null 2>&1; then
  curl https://sh.rustup.rs -sSf | sh -s -- -y --profile minimal --default-toolchain stable
fi

# shellcheck disable=SC1091
source "${HOME}/.cargo/env"

rustup toolchain install stable
rustup component add rustfmt clippy
for target in \
  x86_64-unknown-linux-musl \
  aarch64-unknown-linux-musl \
  riscv64gc-unknown-linux-musl \
  x86_64-unknown-linux-gnu \
  aarch64-unknown-linux-gnu \
  riscv64gc-unknown-linux-gnu; do
  rustup target add "${target}"
done

if ! command -v cross >/dev/null 2>&1; then
  cargo install cross --locked
fi

${SUDO} systemctl enable containerd >/dev/null 2>&1 || true
${SUDO} systemctl restart containerd >/dev/null 2>&1 || true

for cmd in cargo rustc cross containerd ctr curl; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "missing required command after setup: ${cmd}" >&2
    exit 1
  fi
done

echo "linux setup complete"
