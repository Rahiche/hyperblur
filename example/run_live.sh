#!/bin/sh
# Generate native runners in a disposable directory outside the package.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "${TMPDIR:-/tmp}/hyperblur_live.XXXXXX")
echo "Live demo project in $dir"
flutter create --platforms=ios,android --no-pub --org org.hyperblur --project-name live_glass "$dir"
cp "$root/example/lib/live.dart" "$dir/lib/main.dart"
cd "$dir"
flutter pub add hyperblur --path="$root"
if [ "${1:-}" = "--prepare" ]; then exit 0; fi
exec flutter run --release "$@"
