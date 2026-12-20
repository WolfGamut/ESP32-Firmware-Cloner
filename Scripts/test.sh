#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -module-cache-path .build/modules -target arm64-apple-macosx11.0 \
  Sources/ESP32FirmwareCloner/Flash.swift Sources/ESP32FirmwareCloner/ToolRunner.swift \
  Tests/main.swift -o .build/tests
.build/tests
