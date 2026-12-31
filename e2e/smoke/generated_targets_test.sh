#!/usr/bin/env bash
set -euo pipefail

runfiles="${TEST_SRCDIR}/${TEST_WORKSPACE}"

if ! grep -q 'app_packaging_dev$' "${runfiles}/generated_manual_targets"; then
  echo "The generated dev target did not inherit the manual tag" >&2
  exit 1
fi
if ! grep -qF "JVM_FLAGS=('-Dsmoke.jvm.flag=declared value')" "${runfiles}/app_packaging_dev_launch.sh"; then
  echo "The generated dev launcher does not carry the application's jvm_flags" >&2
  exit 1
fi
