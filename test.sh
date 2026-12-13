#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/samples build/cache
swiftc -parse-as-library -swift-version 6 -target "$(uname -m)-apple-macos14" -module-cache-path build/cache Tests/Probe.swift -o build/probe
build/probe build/samples
swiftc -parse-as-library -swift-version 6 -D READER_CHECKS -module-cache-path build/cache -target "$(uname -m)-apple-macos14" App/*.swift Documents/*.swift Viewer/*.swift Workspace/*.swift Tests/ReaderChecks.swift -o build/check
NSUnbufferedIO=YES build/check build/samples "$@"
