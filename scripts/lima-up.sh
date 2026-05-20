#!/usr/bin/env bash
set -euo pipefail

LIMA_INSTANCE="${LIMA_INSTANCE:-edgelet-shim}"

if ! command -v limactl >/dev/null 2>&1; then
  echo "limactl is required. Install Lima first." >&2
  exit 1
fi

if limactl list --format '{{.Name}}' | grep -x "${LIMA_INSTANCE}" >/dev/null 2>&1; then
  echo "starting existing lima instance: ${LIMA_INSTANCE}"
  limactl start "${LIMA_INSTANCE}"
else
  echo "creating lima instance: ${LIMA_INSTANCE}"
  limactl start --name "${LIMA_INSTANCE}" template://default
fi

echo "provisioning lima instance prerequisites"
limactl shell "${LIMA_INSTANCE}" -- bash -lc '
  set -euo pipefail
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update
    sudo apt-get install -y --no-install-recommends \
      ca-certificates curl git build-essential pkg-config \
      protobuf-compiler libseccomp-dev libssl-dev clang cmake musl-tools \
      containerd
  fi
  sudo systemctl enable containerd >/dev/null 2>&1 || true
  sudo systemctl restart containerd >/dev/null 2>&1 || true
'

echo "lima instance ${LIMA_INSTANCE} is ready"
