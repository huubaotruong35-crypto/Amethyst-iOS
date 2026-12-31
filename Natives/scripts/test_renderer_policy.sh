#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
cc -std=c11 -Wall -Wextra -Werror \
  -I "$ROOT/Natives" \
  "$ROOT/Natives/ZLauncherRendererPolicy.c" \
  "$ROOT/Natives/tests/renderer_policy_test.c" \
  -o "$TMP_DIR/renderer_policy_test"
"$TMP_DIR/renderer_policy_test"
