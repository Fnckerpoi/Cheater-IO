#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/src/official-addon/research/navigation-runtime-v1"
output=$(mktemp -d)
trap 'rm -rf "$output"' EXIT
for test in nav_test nav_view_test; do
  "${CC:-clang}" -std=c11 -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
    nav_runtime.c nav_visual.c nav_view.c "$test.c" -o "$output/$test"
  "$output/$test"
done
echo "PASS navigation core and view tests."
