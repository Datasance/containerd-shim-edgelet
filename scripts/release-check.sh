#!/usr/bin/env bash
set -euo pipefail

DIST_DIR="${DIST_DIR:-dist}"
BIN="containerd-shim-edgelet-wasm-v2"

declare -a PLATFORMS=(
  "x86_64-linux-musl"
  "aarch64-linux-musl"
  "riscv64gc-linux-musl"
  "x86_64-linux-gnu"
  "aarch64-linux-gnu"
  "riscv64gc-linux-gnu"
)

if [[ ! -d "${DIST_DIR}" ]]; then
  echo "missing dist directory: ${DIST_DIR}" >&2
  exit 1
fi

for platform in "${PLATFORMS[@]}"; do
  archive="${DIST_DIR}/${BIN}-${platform}.tar.gz"
  checksum="${archive}.sha256"
  [[ -f "${archive}" ]] || { echo "missing archive: ${archive}" >&2; exit 1; }
  [[ -f "${checksum}" ]] || { echo "missing checksum: ${checksum}" >&2; exit 1; }
  (cd "${DIST_DIR}" && sha256sum -c "$(basename "${checksum}")")
done

[[ -f "${DIST_DIR}/SHA256SUMS" ]] || { echo "missing checksum manifest: ${DIST_DIR}/SHA256SUMS" >&2; exit 1; }

echo "release artifact check passed"
