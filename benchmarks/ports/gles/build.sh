#!/bin/bash
set -eu
cd "$(dirname "$0")"
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
python3 -B assets.py "$@"
../../android/gradlew -p . assembleRelease
cp build/outputs/apk/release/*.apk ../../../build/ports/glass.apk
