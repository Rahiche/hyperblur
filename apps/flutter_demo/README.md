# Native Metal demonstration

This Flutter shell calls a separate macOS Metal renderer through a method channel. Its algorithm timings omit the display composite. The preview texture is 1280×720. Rows marked field end before full-size output. The demo retains the older rotated cross algorithms.

Run `flutter pub get` and `flutter run -d macos` in this directory. The package example and measured frame suite live in [example/lib](../../example/lib). See the [protocol](../../doc/BENCHMARKS.md) for the distinction between GPU and Flutter timings.
