#!/usr/bin/env bash
set -euo pipefail

# Containerd 2.x smoke path for edgelet wasm shim.
# - dry-run mode validates command shape in CI/non-root environments.
# - live mode runs a ctr workload against a running containerd daemon.

RUNTIME_TYPE="${RUNTIME_TYPE:-io.containerd.edgelet.wasm.v2}"
HANDLER="${HANDLER:-wasm}"
ALT_HANDLER="${ALT_HANDLER:-wasm-local}"
NAMESPACE="${NAMESPACE:-edgelet-smoke}"
IMAGE="${IMAGE:-ghcr.io/containerd/runwasi/wasi-demo-app:latest}"
CONTAINER_ID="${CONTAINER_ID:-edgelet-wasm-smoke}"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: scripts/smoke-ctr-containerd-v2.sh [--dry-run]

Environment overrides:
  RUNTIME_TYPE   default: io.containerd.edgelet.wasm.v2
  HANDLER        default: wasm
  ALT_HANDLER    default: wasm-local
  NAMESPACE      default: edgelet-smoke
  IMAGE          default: ghcr.io/containerd/runwasi/wasi-demo-app:latest
  CONTAINER_ID   default: edgelet-wasm-smoke

Notes:
  - --dry-run prints the exact commands without executing runtime actions.
  - live mode requires a running containerd and root/sudo permissions.
EOF
}

run_cmd() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '[dry-run] %q ' "$@"
    printf '\n'
    return 0
  fi
  "$@"
}

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "missing required command: $1" >&2
    exit 1
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown arg: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "${DRY_RUN}" -eq 0 ]]; then
  if [[ "$(uname -s)" != "Linux" ]]; then
    echo "live smoke path requires Linux host (or Linux VM)." >&2
    exit 1
  fi
  need_cmd ctr
  need_cmd containerd
  need_cmd containerd-shim-edgelet-wasm-v2
else
  echo "dry-run mode: skipping host binary checks"
fi

echo "==> validating contract inputs"
echo "runtime_type: ${RUNTIME_TYPE}"
echo "handlers: ${HANDLER}, ${ALT_HANDLER}"
echo "namespace: ${NAMESPACE}"

if [[ "${DRY_RUN}" -eq 0 ]]; then
  if ! pgrep -x containerd >/dev/null 2>&1; then
    echo "containerd daemon is not running. start it and retry." >&2
    exit 1
  fi
fi

echo "==> pull wasm image"
run_cmd sudo ctr -n "${NAMESPACE}" images pull "${IMAGE}"

echo "==> execute wasm workload with runtime_type"
run_cmd sudo ctr -n "${NAMESPACE}" run --rm \
  --runtime "${RUNTIME_TYPE}" \
  "${IMAGE}" "${CONTAINER_ID}"

echo "==> smoke path completed"
if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "dry-run mode validated ctr command shape only"
fi
