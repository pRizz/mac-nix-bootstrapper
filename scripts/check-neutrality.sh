#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

forbidden=(
  "Peters-Mac-mini"
  "peterryszkiewicz"
  "macmini"
  "mac-mini-nix-config"
  "git@github.com:pRizz/mac-mini-nix-config.git"
)

failed=0
for token in "${forbidden[@]}"; do
  matches="$(grep -RIn --exclude-dir=.git --exclude=check-neutrality.sh -- "$token" . || true)"
  if [[ -n "$matches" ]]; then
    printf 'Forbidden literal detected: %s\n' "$token"
    printf '%s\n' "$matches"
    failed=1
  fi
done

if [[ "$failed" -ne 0 ]]; then
  printf 'Neutrality check failed. Remove machine/user/repo specific literals.\n' >&2
  exit 1
fi

printf 'Neutrality check passed.\n'
