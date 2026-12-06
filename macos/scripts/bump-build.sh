#!/bin/bash
# Adds 1 to the build number (CFBundleVersion) of both apps in project.yml.
# App Store Connect refuses an upload whose build number it has seen before, so run this
# before every archive:   cd macos && ./scripts/bump-build.sh && xcodegen
set -euo pipefail
cd "$(dirname "$0")/.."
current=$(sed -n 's/.*CFBundleVersion: *"\([0-9]*\)".*/\1/p' project.yml | sort -n | tail -1)
next=$((current + 1))
sed -i '' -E "s/(CFBundleVersion: *\")[0-9]+(\")/\1${next}\2/" project.yml 2>/dev/null \
  || sed -i -E "s/(CFBundleVersion: *\")[0-9]+(\")/\1${next}\2/" project.yml
echo "Build number: $current → $next"
