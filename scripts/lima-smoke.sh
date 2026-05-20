#!/usr/bin/env bash
set -euo pipefail

LIMA_INSTANCE="${LIMA_INSTANCE:-edgelet-shim}"
HOST_REPO="${HOST_REPO:-$(pwd)}"
GUEST_REPO="${GUEST_REPO:-${HOST_REPO}}"
RUNTIME_TYPE="${RUNTIME_TYPE:-io.containerd.edgelet.wasm.v2}"

if ! command -v limactl >/dev/null 2>&1; then
  echo "limactl is required. Install Lima first." >&2
  exit 1
fi

if ! limactl list --format '{{.Name}}' | grep -x "${LIMA_INSTANCE}" >/dev/null 2>&1; then
  echo "lima instance ${LIMA_INSTANCE} does not exist. Run scripts/lima-up.sh first." >&2
  exit 1
fi

limactl shell "${LIMA_INSTANCE}" -- bash -lc "
  set -euo pipefail
  cd '${GUEST_REPO}'
  export CARGO_TARGET_DIR=/tmp/containerd-shim-edgelet-target

  if ! command -v rustup >/dev/null 2>&1; then
    curl https://sh.rustup.rs -sSf | sh -s -- -y --profile minimal --default-toolchain stable
  fi
  source \"\${HOME}/.cargo/env\"
  rustup toolchain install stable

  cargo build --locked --release -p containerd-shim-edgelet-wasm --bin containerd-shim-edgelet-wasm-v2
  sudo install -m 0755 /tmp/containerd-shim-edgelet-target/release/containerd-shim-edgelet-wasm-v2 /usr/local/bin/containerd-shim-edgelet-wasm-v2
  sudo ln -sf /usr/local/bin/containerd-shim-edgelet-wasm-v2 /usr/local/bin/containerd-shim-wasm-v2

  sudo mkdir -p /etc/containerd
  sudo containerd config default | sudo tee /etc/containerd/config.toml >/dev/null
  cat <<'EOF' | sudo tee -a /etc/containerd/config.toml >/dev/null

[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.wasm]
  runtime_type = 'io.containerd.edgelet.wasm.v2'
  runtime_path = '/usr/local/bin/containerd-shim-edgelet-wasm-v2'

[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.wasm-local]
  runtime_type = 'io.containerd.edgelet.wasm.v2'
  runtime_path = '/usr/local/bin/containerd-shim-edgelet-wasm-v2'
EOF

  sudo systemctl restart containerd
  LOG_DIR=/tmp/edgelet-containerd-integration-logs bash scripts/test-containerd-integration.sh
"

echo "lima smoke completed (required runwasi gate enforced)"
