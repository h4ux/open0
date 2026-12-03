#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Fails if files contain personal, network or secret data. Prints file:line only,
# never the matched text, so CI logs do not repeat a leak.
#   check-leaks.sh            staged content (pre-commit)
#   check-leaks.sh --all      every tracked or untracked, non-ignored file
# Put your own words (name, email, hostnames) in .leak-patterns (gitignored), one regex per line.
set -uo pipefail
export LC_ALL=C   # binary files must not abort the scan
cd "$(git rev-parse --show-toplevel)"
mode="${1:-staged}"

patterns=(
  '[0-9A-Za-z-]+\.ts\.net'
  '(^|[^0-9.])100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}([^0-9]|$)'
  '(^|[^0-9.])(10\.[0-9]{1,3}|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.[0-9]{1,3}\.[0-9]{1,3}([^0-9]|$)'
  'fd7a:115c:a1e0:[0-9a-f]'
  '/(Users|home)/[A-Za-z0-9._-]+/'
  '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
  'tskey-[A-Za-z0-9-]+'
  'BEGIN [A-Z ]*PRIVATE KEY'
  '(ghp|gho|ghs|github_pat)_[A-Za-z0-9_]{20,}'
  'AKIA[0-9A-Z]{16}'
  'DEVELOPMENT_TEAM *[=:] *"?[A-Z0-9]{10}'
  'porthole://pair\?[^ "]*[?&]t=[A-Za-z0-9_-]{16,}'
  'claude\.ai/code/session_'
)
# Documentation placeholders and public addresses that are safe.
allow='(example\.(com|org|net|ts\.net)|[a-z]+\.example\.ts\.net|git@github\.com|noreply@anthropic\.com|support@open0\.dev|users\.noreply\.github\.com|100\.64\.0\.(0|1)([^0-9]|$)|100\.101\.102\.103|100\.127\.255\.255|192\.168\.0\.1([^0-9]|$))'

if [ "$mode" = "--all" ]; then
  list() { git ls-files -z --cached --others --exclude-standard; }
  show() { cat -- "$1" 2>/dev/null; }
else
  list() { git diff --cached --name-only -z --diff-filter=ACMR; }
  show() { git show ":$1"; }
fi

bad=0
# Blocks personal files even if force-added.
blocked='(^|/)(host\.json|Local\.xcconfig|\.env(\..*)?|\.leak-patterns)$|\.(p8|p12|pem|key|cer|mobileprovision|provisionprofile)$'
if [ -f .leak-patterns ]; then
  while IFS= read -r p; do [ -n "$p" ] && patterns+=("$p"); done < .leak-patterns
fi
joined=$(IFS='|'; echo "${patterns[*]}")

while IFS= read -r -d '' f; do
  if printf '%s' "$f" | grep -qE "$blocked"; then echo "blocked file: $f"; bad=1; continue; fi
  case "$f" in scripts/check-leaks.sh|LICENSE) continue ;; esac
  # Remove safe placeholders first, so a real value on the same line is still caught.
  hits=$(show "$f" | sed -E "s#$allow##g" | grep -nIE -- "$joined" | cut -d: -f1)
  for n in $hits; do echo "possible leak: $f:$n"; bad=1; done
done < <(list)

if [ "$bad" = 1 ]; then
  echo "Use placeholders such as you@example.com, studio.example.ts.net or 100.101.102.103."
  exit 1
fi
echo "No leaks found."
