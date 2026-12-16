#!/bin/bash
# Run in a logged-in macOS session. No Xcode test bundle or live gateway needed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
SDK="${SDKROOT:-$(xcrun --show-sdk-path)}"
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swift build --package-path "$ROOT" --sdk "$SDK" --build-system native
BUILD="$(swift build --package-path "$ROOT" --sdk "$SDK" --build-system native --show-bin-path)"
cd "$TEMP"
# Both bundled and development lookups resolve to this stub.
cat > gateway <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> gateway.calls
exit 1
STUB
chmod +x gateway
swiftc -sdk "$SDK" -parse-as-library -I "$BUILD/Modules" "$ROOT/Tests/ConsoleSmokeTests.swift" \
    "$BUILD"/LANProxyGatewayApp.build/*.swift.o -o ConsoleSmokeTests
./ConsoleSmokeTests
