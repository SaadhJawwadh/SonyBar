#!/usr/bin/env bash
# Quick one-command installer for SonyBar on Apple Silicon Mac
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "${ROOT_DIR}/build_dmg.sh" --install
