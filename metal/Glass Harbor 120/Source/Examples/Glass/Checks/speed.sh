#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
(cd ../.. && swift build -c release) >&2
build=$(cd ../.. && swift build -c release --show-bin-path)
xcrun swiftc -O App/Field.swift App/Track.swift Checks/Speed.swift -I "$build/Modules" "$build"/HyperBlurMetal.build/*.o -o "$build/speed"
exec "$build/speed" "$@"
