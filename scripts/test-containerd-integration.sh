#!/usr/bin/env bash
set -euo pipefail

RUNTIME_TYPE="${RUNTIME_TYPE:-io.containerd.edgelet.wasm.v2}"
NAMESPACE="${NAMESPACE:-edgelet-smoke}"
RUNWASI_IMAGE="${RUNWASI_IMAGE:-ghcr.io/containerd/runwasi/wasi-demo-app:latest}"
RUNWASI_CONTAINER="${RUNWASI_CONTAINER:-testwasm}"
LOG_DIR="${LOG_DIR:-.artifacts/containerd-integration}"

usage() {
  cat <<'EOF'
Usage: scripts/test-containerd-integration.sh
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi
if [[ $# -gt 0 ]]; then
  echo "unknown argument(s): $*" >&2
  usage >&2
  exit 1
fi

mkdir -p "${LOG_DIR}"
PULL_LOG="${LOG_DIR}/runwasi-pull.log"
RUN_LOG="${LOG_DIR}/runwasi-run.log"
DIAG_LOG="${LOG_DIR}/containerd-diag.log"

fail_with_diag() {
  {
    echo "==== systemctl status containerd ===="
    ${SUDO} systemctl status containerd || true
    echo
    echo "==== journalctl -u containerd (tail) ===="
    ${SUDO} journalctl -u containerd -n 200 --no-pager || true
  } >"${DIAG_LOG}" 2>&1
  echo "integration failed; diagnostics saved under ${LOG_DIR}" >&2
  exit 1
}

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "containerd integration requires Linux host." >&2
  exit 1
fi

if [[ "${EUID}" -eq 0 ]]; then
  SUDO=""
elif command -v sudo >/dev/null 2>&1; then
  SUDO="sudo"
else
  echo "sudo is required for containerd integration on non-root user" >&2
  exit 1
fi

for cmd in ctr containerd containerd-shim-edgelet-wasm-v2; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "missing required command: ${cmd}" >&2
    exit 1
  fi
done

if ! command -v containerd-shim-wasm-v2 >/dev/null 2>&1; then
  if [[ -n "${SUDO}" ]]; then
    ${SUDO} ln -sf "$(command -v containerd-shim-edgelet-wasm-v2)" /usr/local/bin/containerd-shim-wasm-v2
  else
    ln -sf "$(command -v containerd-shim-edgelet-wasm-v2)" /usr/local/bin/containerd-shim-wasm-v2
  fi
fi

# Ensure runtime task directories exist and clear stale test IDs.
if [[ -n "${SUDO}" ]]; then
  ${SUDO} pkill -f "containerd-shim-edgelet-wasm-v2 -namespace ${NAMESPACE} -id ${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  ${SUDO} pkill -f "containerd-shim-wasm-v2 -namespace ${NAMESPACE} -id ${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  ${SUDO} mkdir -p "/run/containerd/io.containerd.runtime.v2.task/${NAMESPACE}"
  ${SUDO} ctr -n "${NAMESPACE}" task kill -s SIGKILL "${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  ${SUDO} ctr -n "${NAMESPACE}" task rm -f "${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  ${SUDO} ctr -n "${NAMESPACE}" container rm "${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  ${SUDO} rm -rf "/run/containerd/io.containerd.runtime.v2.task/${NAMESPACE}/${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
else
  pkill -f "containerd-shim-edgelet-wasm-v2 -namespace ${NAMESPACE} -id ${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  pkill -f "containerd-shim-wasm-v2 -namespace ${NAMESPACE} -id ${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  mkdir -p "/run/containerd/io.containerd.runtime.v2.task/${NAMESPACE}"
  ctr -n "${NAMESPACE}" task kill -s SIGKILL "${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  ctr -n "${NAMESPACE}" task rm -f "${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  ctr -n "${NAMESPACE}" container rm "${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
  rm -rf "/run/containerd/io.containerd.runtime.v2.task/${NAMESPACE}/${RUNWASI_CONTAINER}" >/dev/null 2>&1 || true
fi

if ! pgrep -x containerd >/dev/null 2>&1; then
  echo "containerd daemon is not running." >&2
  fail_with_diag
fi

echo "==> official runwasi gate: pull image"
if ! ${SUDO} ctr images pull "${RUNWASI_IMAGE}" >"${PULL_LOG}" 2>&1; then
  fail_with_diag
fi

run_required_gate() {
  local container_id="$1"
  echo "==> official runwasi gate: run image (${container_id})"
  if command -v timeout >/dev/null 2>&1; then
    RUN_CMD=("${SUDO}" timeout --preserve-status 120 ctr run --rm --runtime="${RUNTIME_TYPE}" "${RUNWASI_IMAGE}" "${container_id}")
  else
    RUN_CMD=("${SUDO}" ctr run --rm --runtime="${RUNTIME_TYPE}" "${RUNWASI_IMAGE}" "${container_id}")
  fi
  "${RUN_CMD[@]}" >"${RUN_LOG}" 2>&1
}

runwasi_output_indicates_success() {
  grep -q "This is a song that never ends" "${RUN_LOG}"
}

if ! run_required_gate "${RUNWASI_CONTAINER}"; then
  if runwasi_output_indicates_success; then
    echo "runwasi workload produced expected output (long-running demo), treating gate as pass" >>"${RUN_LOG}"
  elif grep -q "file exists" "${RUN_LOG}"; then
    retry_container="${RUNWASI_CONTAINER}-$(date +%s)"
    echo "runwasi container id collision detected, retrying with ${retry_container}" >>"${RUN_LOG}"
    if ! run_required_gate "${retry_container}"; then
      if runwasi_output_indicates_success; then
        echo "runwasi workload produced expected output after retry, treating gate as pass" >>"${RUN_LOG}"
      else
        fail_with_diag
      fi
    fi
  else
    fail_with_diag
  fi
fi

echo "containerd integration passed"
