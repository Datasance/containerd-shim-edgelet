#!/usr/bin/env bash
set -euo pipefail

LIMA_INSTANCE="${LIMA_INSTANCE:-edgelet-shim}"
DELETE_INSTANCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --delete)
      DELETE_INSTANCE=1
      shift
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if ! command -v limactl >/dev/null 2>&1; then
  echo "limactl is required. Install Lima first." >&2
  exit 1
fi

if ! limactl list --format '{{.Name}}' | grep -x "${LIMA_INSTANCE}" >/dev/null 2>&1; then
  echo "lima instance ${LIMA_INSTANCE} does not exist."
  exit 0
fi

if [[ "${DELETE_INSTANCE}" -eq 1 ]]; then
  limactl delete -f "${LIMA_INSTANCE}"
  echo "deleted lima instance ${LIMA_INSTANCE}"
else
  limactl stop "${LIMA_INSTANCE}"
  echo "stopped lima instance ${LIMA_INSTANCE} (use --delete to remove)"
fi
