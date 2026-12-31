#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "$1" >&2
  exit 1
}

# JAVABASE is external/<repo> for a hermetic JDK. Bazel 8 and later only stage
# external repositories next to the main one.
case "$1" in
  /*) java="$1/bin/java" ;;
  *) java="${TEST_SRCDIR}/${1#external/}/bin/java" ;;
esac
[[ -x "$java" ]] || fail "No Java runtime at $java"
output_dir="${TEST_SRCDIR}/${TEST_WORKSPACE}/app_packaging-quarkus-app"
app_dir="${output_dir}/quarkus-app"

# Configured parent-first artifacts belong to the boot class path.
[[ -n "$(find -L "${app_dir}/lib/boot" -name 'org.reactivestreams.reactive-streams-*.jar')" ]] ||
  fail "The configured parent-first artifact is not in lib/boot"

# rules_jvm_external file names must not reach the package.
stamped=$(find -L "$output_dir" -name '*processed_*')
[[ -z "$stamped" ]] || fail "Unexpected stamped jar names: $stamped"

# Working files of the Quarkifier must not be packaged.
[[ ! -e "${output_dir}/BUILD" ]] || fail "The project marker is still in $output_dir"

grep -q 'kind: Deployment' "${output_dir}/kubernetes/kubernetes.yml" ||
  fail "The Kubernetes manifests were not generated"

# The JVM ignores an archive that does not match its jars, so look for classes
# loaded from it. The system property stops Quarkus right after its startup, with
# a non-zero exit code.
[[ -f "${app_dir}/app-cds.jsa" ]] || fail "The AppCDS archive was not generated"
cd "$app_dir"
log="${TEST_TMPDIR}/class-load.log"
"$java" -XX:SharedArchiveFile=app-cds.jsa "-Xlog:class+load:file=${log}" \
  -Dquarkus.appcds.generate=true -jar quarkus-run.jar > "${TEST_TMPDIR}/app.log" 2>&1 || true
grep -q 'shared objects file (top)' "$log" || {
  cat "${TEST_TMPDIR}/app.log" >&2
  fail "The JVM did not load classes from the AppCDS archive"
}
