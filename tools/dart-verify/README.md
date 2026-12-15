# dart-verify

Checks that run without the Flutter SDK. They are a safety net for places where
`flutter test` and `flutter analyze` are not available. With the SDK installed,
use the normal commands instead.

- `run_tests.sh` runs the pure-Dart unit tests with a tiny stand-in for
  `package:flutter_test` (`flutter_test_shim/`). Files that need Flutter are
  reported as skipped, never as passed.
- `analyze.sh` runs the Dart analyzer and prints only what is not in
  `baseline_keys.txt`. The baseline holds the "package:flutter not found" noise
  that the Phase 2 code produces, so what remains is syntax errors, typos,
  missing project symbols and unused code. New Flutter widget names show up here
  once and need a human look.
- `check_style.py` looks for emoji, arrows, middle dots and exclamation marks in
  copy, avoided APIs, and relative imports that point nowhere.

What these cannot do: build the app, lay out a widget or run a screen. Widget
code is checked by reading and by the analyzer only.
