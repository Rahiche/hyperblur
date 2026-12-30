#!/bin/sh
# Create a disposable runner with the original 128-frame AVC test reel.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "${TMPDIR:-/tmp}/hb_video.XXXXXX")
echo "Video demo project in $dir"
flutter create --platforms=ios,android --no-pub --org org.hyperblur --project-name hb_video_demo "$dir"
cp "$root/example/lib/video.dart" "$dir/lib/main.dart"
cp "$root/benchmarks/ports/gles/reel.mp4" "$dir/reel.mp4"
cd "$dir"
cat > pubspec.yaml <<EOF
name: hb_video_demo
version: 1.0.0+1
publish_to: none
environment:
  sdk: '>=3.8.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  hyperblur:
    path: "$root"
flutter:
  uses-material-design: true
  assets:
    - reel.mp4
EOF
flutter pub get
if [ "${1:-}" = "--prepare" ]; then exit 0; fi
exec flutter run --release "$@"
