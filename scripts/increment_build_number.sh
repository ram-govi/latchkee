#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="$DIR/scripts/Version.xcconfig"

if [ ! -f "$CONFIG" ]; then
    cat << 'EOF' > "$CONFIG"
CURRENT_PROJECT_VERSION = 80
MARKETING_VERSION = 0.3.0
EOF
fi

CURRENT=$(grep "CURRENT_PROJECT_VERSION" "$CONFIG" | awk -F'=' '{print $2}' | tr -d '[:space:]')
NEXT=$((CURRENT + 1))

# Update Version.xcconfig
sed -i '' "s/CURRENT_PROJECT_VERSION = .*/CURRENT_PROJECT_VERSION = $NEXT/" "$CONFIG"

echo "==> Build number incremented: $CURRENT -> $NEXT (in scripts/Version.xcconfig)"
