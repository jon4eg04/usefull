#!/usr/bin/env bash
# Isolated test of the actual download, validation, replace and sequencing
# functions. No production paths, scheduler changes, or network calls.
set -Eeuo pipefail
base=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source "$base/codex-agents-sync"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

logger() { :; }
fixture="$base/skills/engineering-standards/SKILL.md"
curl() {
  local output=""
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == '-o' ]]; then output="$2"; shift; fi
    shift
  done
  [[ -n "$output" ]] || return 1
  case "${mock_mode:-valid}" in
    valid) cp "$fixture" "$output";;
    truncated) head -n 25 "$fixture" > "$output";;
    failed) return 7;;
    altered) sed 's/version: "1.0.0"/version: "1.0.1"/' "$fixture" > "$output";;
  esac
}

target="$tmp/SKILL.md"
validate_skill "$fixture"
validate_agents "$base/AGENTS.md"
sync_one 'ignored' "$target" validate_skill
cmp -s "$fixture" "$target"
inode=$(stat -c '%i' "$target")
sync_one 'ignored' "$target" validate_skill
[[ $(stat -c '%i' "$target") == "$inode" ]]

mock_mode=truncated
if sync_one 'ignored' "$target" validate_skill; then exit 1; fi
cmp -s "$fixture" "$target"
mock_mode=failed
if sync_one 'ignored' "$target" validate_skill; then exit 1; fi
cmp -s "$fixture" "$target"

mock_mode=altered
sync_one 'ignored' "$target" validate_skill
grep -Fxq '  version: "1.0.1"' "$target"
[[ $(stat -c '%i' "$target") != "$inode" ]]
[[ -z $(find "$tmp" -name '.sync.*' -print) ]]

ln -s "$target" "$tmp/unmanaged"
if sync_one 'ignored' "$tmp/unmanaged" validate_skill; then exit 1; fi
[[ -L "$tmp/unmanaged" ]]
grep -Fxq '  version: "1.0.1"' "$target"

# A failed skill refresh must prevent the policy refresh.
(
  sync_one() { printf '%s\n' "$1" >> "$tmp/sequence-fail"; return 1; }
  if sync_policy; then exit 1; fi
  [[ $(cat "$tmp/sequence-fail") == 'skills/engineering-standards/SKILL.md' ]]
)
(
  sync_one() { printf '%s\n' "$1" >> "$tmp/sequence-ok"; }
  sync_policy
  printf '%s\n' 'skills/engineering-standards/SKILL.md' 'AGENTS.md' | diff -u - "$tmp/sequence-ok"
)
echo "PASS: initial install, no-op, bad download retention, valid update, symlink rejection, and policy ordering."
