#!/usr/bin/env bash
# Fails when the app's shipped Dart code uses a networking API or package
# that tool/check_no_network.dart lists; that file describes what it checks.
set -euo pipefail

cd "$(dirname "$0")/.."
flutter pub get --enforce-lockfile > /dev/null
dart tool/check_no_network.dart
echo "No listed networking API or package found in the shipped Dart code."
