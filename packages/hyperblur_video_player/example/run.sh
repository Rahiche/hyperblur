#!/bin/sh
set -eu
package=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "${TMPDIR:-/tmp}/hb_player.XXXXXX")
echo "Video player example in $dir"
flutter create --org org.hyperblur --no-pub --platforms=ios,android --project-name hb_player "$dir"
cp "$package/example/main.dart" "$dir/lib/main.dart"
cp "$package/../../benchmarks/ports/gles/reel.mp4" "$dir/reel.mp4"
cd "$dir"
cat >pubspec.yaml <<YAML
name: hb_player
version: 1.0.0+1
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  flutter:
    sdk: flutter
  hyperblur_video_player:
    path: "$package"
  video_player: ^2.11.1
flutter:
  uses-material-design: true
  assets:
    - reel.mp4
YAML
flutter pub get
if [ "${1:-}" = --prepare ]; then exit 0; fi
exec flutter run --release "$@"
