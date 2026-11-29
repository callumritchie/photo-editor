#!/usr/bin/env bash
# Flag raw colours and system text styles in the Mac app outside DesignSystem/ (see DESIGN.md).
# Views must take colour, type and motion from FX (DesignSystem/Tokens.swift).
# Exit code: 0 when clean; 1 with --strict when anything is found (default is warning only).
set -euo pipefail
cd "$(dirname "$0")/../app/Sources/PhotoEditor"
pattern='Color\(hex:|accentColor|\.(white|black)\.opacity|Color\.(white|black)\b|foregroundStyle\(\.secondary\)|\.font\(\.(headline|caption|callout)\)'
hits=$(grep -rnE "$pattern" --include='*.swift' . | grep -v '^\./DesignSystem/' || true)
if [ -z "$hits" ]; then
  echo "design tokens: clean"
  exit 0
fi
count=$(printf '%s\n' "$hits" | wc -l | tr -d ' ')
echo "design tokens: $count raw colour or system style uses outside DesignSystem/ (use FX tokens; see DESIGN.md):"
printf '%s\n' "$hits" | sed 's/^/  /'
[ "${1:-}" = "--strict" ] && exit 1 || exit 0
