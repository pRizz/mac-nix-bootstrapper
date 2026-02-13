#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

bash -n bootstrap.sh
./scripts/check-neutrality.sh

printf 'Smoke tests passed.\n'
