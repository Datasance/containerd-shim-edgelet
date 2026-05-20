#!/usr/bin/env bash
set -euo pipefail

BIN="containerd-shim-edgelet-wasm-v2"
PACKAGE="containerd-shim-edgelet-wasm"
DIST_DIR="${DIST_DIR:-dist}"

declare -a TARGETS=(
  "x86_64-unknown-linux-musl:x86_64-linux-musl"
  "aarch64-unknown-linux-musl:aarch64-linux-musl"
  "riscv64gc-unknown-linux-musl:riscv64gc-linux-musl"
  "x86_64-unknown-linux-gnu:x86_64-linux-gnu"
  "aarch64-unknown-linux-gnu:aarch64-linux-gnu"
  "riscv64gc-unknown-linux-gnu:riscv64gc-linux-gnu"
)

if ! command -v cross >/dev/null 2>&1; then
  echo "cross is required. Install with: cargo install cross --locked" >&2
  exit 1
fi

mkdir -p "${DIST_DIR}"

for item in "${TARGETS[@]}"; do
  target="${item%%:*}"
  platform="${item##*:}"
  archive="${DIST_DIR}/${BIN}-${platform}.tar.gz"
  checksum="${archive}.sha256"

  echo "==> build ${target}"
  cross build --locked --release --target "${target}" -p "${PACKAGE}" --bin "${BIN}"

  tmpdir="$(mktemp -d)"
  cp "target/${target}/release/${BIN}" "${tmpdir}/${BIN}"
  tar -czf "${archive}" -C "${tmpdir}" "${BIN}"
  sha256sum "${archive}" >"${checksum}"
  rm -rf "${tmpdir}"
done

cat "${DIST_DIR}"/*.sha256 > "${DIST_DIR}/SHA256SUMS"
echo "dist artifacts created in ${DIST_DIR}"
