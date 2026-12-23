#!/usr/bin/env bash
set -uo pipefail

# Resolve runfiles directory
if [ -z "${RUNFILES_DIR:-}" ]; then
  if [ -z "${TEST_SRCDIR:-}" ]; then
    RUNFILES_DIR="${BASH_SOURCE[0]}.runfiles"
  else
    RUNFILES_DIR="$TEST_SRCDIR"
  fi
fi

WORKSPACE_DIR="${RUNFILES_DIR}/%{workspace}"
TOOL_JAR="${WORKSPACE_DIR}/%{tool_jar}"
JAVA="${WORKSPACE_DIR}/%{java_home}/bin/java"
MODEL_FILE="${WORKSPACE_DIR}/%{model_file}"
COVERAGE_ENABLED="%{coverage_enabled}"
QUARKUS_JACOCO_PRESENT="%{quarkus_jacoco_present}"
JACOCO_RUNNER="${WORKSPACE_DIR}/%{jacoco_runner}"
COVERAGE_REPORTER="${WORKSPACE_DIR}/%{coverage_reporter}"
COVERAGE_JARS_SOURCE="${WORKSPACE_DIR}/%{coverage_jars_file}"
TEST_KIND="%{test_kind}"
ARTIFACT_TYPE="%{artifact_type}"
ARTIFACT_PATH="${WORKSPACE_DIR}/%{artifact_path}"

# Validate packaged integration artifacts before TEST-mode model generation.
if [ "$TEST_KIND" = "integration" ]; then
  if [ "$ARTIFACT_TYPE" = "native" ]; then
    if [ ! -x "$ARTIFACT_PATH" ]; then
      echo "ERROR: Quarkus native integration-test artifact is missing or not executable: $ARTIFACT_PATH" >&2
      exit 1
    fi
  elif [ "$ARTIFACT_TYPE" = "jar" ]; then
    if [ ! -f "$ARTIFACT_PATH" ]; then
      echo "ERROR: Quarkus Fast JAR runner is missing: $ARTIFACT_PATH" >&2
      exit 1
    fi
  else
    echo "ERROR: Unsupported Quarkus integration-test artifact type: $ARTIFACT_TYPE" >&2
    exit 1
  fi
fi

# The augmentation JVM resolves artifact paths recorded in the model file by
# joining them against the current working directory, so we must `cd` into
# a directory that behaves like a Bazel execroot (i.e. one where
# `bazel-out/<config>/bin/...` bin-relative paths resolve to real build
# outputs). Locally, all actions share one persistent execroot, so simply
# truncating the model file's realpath at "/bazel-out/" happens to work.
# Remotely (e.g. Buildbarn), each action gets an ephemeral sandbox that only
# contains this action's declared inputs at their runfiles-relative paths, so
# that heuristic points at a directory that doesn't contain the bin-relative
# build outputs, causing a NoSuchFileException. Instead, synthesize a scratch
# "exec root" out of symlinks that always point back into the runfiles tree,
# which is guaranteed to contain everything this action declared as inputs in
# both environments.
#
# Bazel places a test's runfiles directory as a sibling of the test binary
# itself: bazel-out/<config>/bin/<pkg>/<target>.runfiles. So stripping the
# model file's own package directory (a value we know exactly, via
# %{model_file}'s short_path) off of dirname($RUNFILES_DIR) recovers
# bazel-out/<config>/bin exactly - without any fragile guessing based on the
# model file's resolved (runfiles-nested) real path.
MODEL_SHORT_PATH="%{model_file}"
MODEL_PKG_DIR=$(dirname "$MODEL_SHORT_PATH")
RUNFILES_PARENT=$(dirname "$RUNFILES_DIR")
if [ "$MODEL_PKG_DIR" = "." ]; then
  BIN_DIR_ACTUAL="$RUNFILES_PARENT"
else
  BIN_DIR_ACTUAL="${RUNFILES_PARENT%/"$MODEL_PKG_DIR"}"
fi

# Main-repo bin-relative paths (e.g. bazel-out/<config>/bin/apps/...)
# resolve to the corresponding package inside the runfiles tree; external-repo
# bin-relative paths (bazel-out/<config>/bin/external/<repo>/...) and
# external-repo *source* paths (external/<repo>/..., with no bazel-out prefix
# at all) both resolve via the runfiles root, which contains every external
# repo's runfiles alongside the main workspace's.
_populate_bin_dir() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"
  for entry in "$WORKSPACE_DIR"/*/; do
    local entry_name
    entry_name=$(basename "$entry")
    ln -s "$WORKSPACE_DIR/$entry_name" "$bin_dir/$entry_name"
  done
  ln -s "$RUNFILES_DIR" "$bin_dir/external"
}

case "$BIN_DIR_ACTUAL" in
  */bazel-out/*)
    CONFIG_BIN="${BIN_DIR_ACTUAL#*/bazel-out/}"
    MODEL_EXEC_ROOT=$(mktemp -d)
    _populate_bin_dir "$MODEL_EXEC_ROOT/bazel-out/$CONFIG_BIN"
    ln -s "$RUNFILES_DIR" "$MODEL_EXEC_ROOT/external"

    # Starlark transitions applied to some of the test's inputs (e.g.
    # rules_quarkus' own disable_coverage_transition, forced onto a test's
    # `deps` so instrumentation never leaks into the artifacts Quarkus
    # augments) build those inputs under a *different*
    # bazel-out/<config>/bin directory than the test binary's own runfiles
    # live under - Bazel disambiguates the split config by appending a
    # "-ST-<hash>" suffix to its directory name. The model file records each
    # artifact's path using whichever config actually produced it, so a
    # transitioned dependency's recorded path won't be under $CONFIG_BIN
    # above, even though every declared input - regardless of which config
    # produced it - still lands in this same runfiles tree (Bazel collapses
    # away config-specific bin/ prefixes when staging runfiles). So just
    # synthesize a matching bazel-out/<config>/bin directory for every config
    # actually referenced anywhere in the model file, each pointing at the
    # same runfiles-backed package layout.
    while IFS= read -r other_config_bin; do
      if [ -n "$other_config_bin" ] && [ "$other_config_bin/bin" != "$CONFIG_BIN" ]; then
        _populate_bin_dir "$MODEL_EXEC_ROOT/bazel-out/$other_config_bin/bin"
      fi
    done < <(grep -oE 'bazel-out/[^/"]+/bin' "$MODEL_FILE" | sed -E 's#^bazel-out/##; s#/bin$##' | sort -u)
    ;;
  *) MODEL_EXEC_ROOT="$WORKSPACE_DIR" ;;
esac

# Stream classpaths into temp files using awk (O(n), safe with special chars in paths).
# Each source file has separator-delimited relative paths; we prefix with WORKSPACE_DIR.
# The prefix and separator are passed via the environment: ENVIRON values are
# byte-exact, whereas awk -v would reinterpret backslash escape sequences.
_prefix_entries() {
  local sep="$1" src="$2" dest="$3"
  CP_PREFIX="${WORKSPACE_DIR}/" CP_SEP="$sep" awk \
    'BEGIN{FS=ENVIRON["CP_SEP"]; OFS=FS; p=ENVIRON["CP_PREFIX"]} {for(i=1;i<=NF;i++) $i=p $i; print}' \
    < "$src" > "$dest"
}

_realpath_entries() {
  local src="$1" dest="$2"
  while IFS=: read -ra ENTRIES; do
    local first=true
    for entry in "${ENTRIES[@]}"; do
      if [ "$first" = false ]; then printf ':' >> "$dest"; fi
      local resolved
      resolved=$(realpath "$entry") || { echo "ERROR: realpath failed for '$entry'" >&2; return 1; }
      printf '%s' "$resolved" >> "$dest"
      first=false
    done
  done < "$src"
}

# Runtime classpath (app + test jars, for both JUnit -cp and quarkifier)
APP_CP_FILE=$(mktemp)
_prefix_entries ":" "${WORKSPACE_DIR}/%{classpath_file}" "$APP_CP_FILE"
MODEL_APP_CP_FILE=$(mktemp)
_realpath_entries "$APP_CP_FILE" "$MODEL_APP_CP_FILE" || exit 1

# Direct dep jars: comma-separated in source, prefix each entry.
# Produces two files: comma-separated (for integration roots / test discovery)
# and colon-separated (for --local-app-jars-file).
DIRECT_JARS_FILE=$(mktemp)
_prefix_entries "," "${WORKSPACE_DIR}/%{direct_jars_file}" "$DIRECT_JARS_FILE"

# Coverage analysis includes every local runtime jar, including Quarkus
# extension runtimes that must stay excluded from application roots.
COVERAGE_JARS_FILE=""
if [ "$COVERAGE_ENABLED" = "true" ]; then
  COVERAGE_JARS_FILE=$(mktemp)
  _prefix_entries "," "$COVERAGE_JARS_SOURCE" "$COVERAGE_JARS_FILE"
fi

LOCAL_APP_JARS_FILE=$(mktemp)
while IFS=, read -ra JAR_ENTRIES; do
  first=true
  for jar_path in "${JAR_ENTRIES[@]}"; do
    if [ "$first" = false ]; then printf ':' >> "$LOCAL_APP_JARS_FILE"; fi
    resolved_jar=$(realpath "$jar_path") || { echo "ERROR: realpath failed for '$jar_path'" >&2; exit 1; }
    printf '%s' "$resolved_jar" >> "$LOCAL_APP_JARS_FILE"
    first=false
  done
done < "$DIRECT_JARS_FILE"

# Phase 1: Generate serialized ApplicationModel at test time.
MODEL_DIR=$(mktemp -d)
ARTIFACT_METADATA_DIR=""
_cleanup_test_dirs() {
  rm -rf "$MODEL_DIR"
  if [ -n "$ARTIFACT_METADATA_DIR" ]; then
    rm -rf "$ARTIFACT_METADATA_DIR"
  fi
}
trap _cleanup_test_dirs EXIT

(cd "$MODEL_EXEC_ROOT" && "$JAVA" \
  -Djava.util.logging.manager=org.jboss.logmanager.LogManager \
  -jar "$TOOL_JAR" \
  augmentation \
  --application-classpath-file "$MODEL_APP_CP_FILE" \
  --output-dir "$MODEL_DIR" \
  --mode test \
  --application-model "$MODEL_FILE" \
  --local-app-jars-file "$LOCAL_APP_JARS_FILE" \
  --app-name %{app_name})

if [ $? -ne 0 ]; then
  rm -f "$APP_CP_FILE" "$MODEL_APP_CP_FILE" "$LOCAL_APP_JARS_FILE" "$DIRECT_JARS_FILE" "$COVERAGE_JARS_FILE"
  echo "ERROR: Quarkifier test model generation failed" >&2
  exit 1
fi

# Keep APP_CP_FILE and DIRECT_JARS_FILE for phase 2; clean the rest.
rm -f "$MODEL_APP_CP_FILE" "$LOCAL_APP_JARS_FILE"

if [ ! -f "$MODEL_DIR/test-app-model.dat" ] ||
    [ ! -f "$MODEL_DIR/test-additional-app-roots.txt" ]; then
  rm -f "$APP_CP_FILE" "$DIRECT_JARS_FILE" "$COVERAGE_JARS_FILE"
  echo "ERROR: Serialized test model or additional application roots were not generated" >&2
  exit 1
fi

# Phase 2: Run JUnit with the serialized model.
# QuarkusTest obtains the application root from the serialized model. Additional
# local module roots use model paths too, avoiding duplicate runfiles aliases.
# Integration tests still need OUTPUT_SOURCES_DIR for Dev Services bootstrap.
# Auto-discover test classes from user jars if no explicit selectors were given.
# Unit tests follow JUnit's default naming pattern while integration tests
# follow the Maven Failsafe-compatible *IT convention.
TEST_ARGS="%{test_args}"
JAR_CMD="${WORKSPACE_DIR}/%{java_home}/bin/jar"
if ! echo "$TEST_ARGS" | grep -q '\-\-select-\|--scan-'; then
  while IFS=, read -ra JAR_ENTRIES; do
    for jar_path in "${JAR_ENTRIES[@]}"; do
      if [ -f "$jar_path" ]; then
        while IFS= read -r cls; do
          cls="${cls%.class}"
          cls="${cls//\//.}"
          if [ "$TEST_KIND" = "integration" ] && echo "$cls" | grep -qE 'IT$'; then
            TEST_ARGS="${TEST_ARGS} --select-class=${cls}"
          elif [ "$TEST_KIND" != "integration" ] &&
              echo "$cls" | grep -qE '(^Test|[.$]Test|Tests?$)' &&
              ! echo "$cls" | grep -qE 'IT$'; then
            TEST_ARGS="${TEST_ARGS} --select-class=${cls}"
          fi
        done < <("$JAR_CMD" tf "$jar_path" 2>/dev/null | grep '\.class$' | grep -v '\$')
      fi
    done
  done < "$DIRECT_JARS_FILE"
fi

REPORTS_DIR=$(mktemp -d "${TEST_TMPDIR:-/tmp}/junit-console-reports.XXXXXX")

# ConsoleLauncher writes one JUnit XML document per test engine. Bazel expects
# one XML_OUTPUT_FILE, so wrap those trusted documents in a testsuites root.
# This report is diagnostic output only; its contents never determine the test
# exit code.
_write_bazel_test_xml() {
  local output="$1"
  local reports_dir="$2"
  local report_list
  local tmp_output="${output}.tmp.$$"
  local merge_failed=0

  report_list=$(mktemp "${TEST_TMPDIR:-/tmp}/junit-report-list.XXXXXX")
  if ! find "$reports_dir" -maxdepth 1 -type f -name 'TEST-*.xml' -print |
      LC_ALL=C sort > "$report_list"; then
    rm -f "$report_list"
    return 1
  fi
  if [ ! -s "$report_list" ]; then
    rm -f "$report_list"
    return 1
  fi

  mkdir -p "$(dirname "$output")"
  {
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>'
    printf '%s\n' '<testsuites>'
    while IFS= read -r report; do
      # JUnit emits a single XML declaration on the first line of every file.
      if ! tail -n +2 "$report"; then
        merge_failed=1
        break
      fi
    done < "$report_list"
    printf '%s\n' '</testsuites>'
  } > "$tmp_output"
  rm -f "$report_list"

  if [ "$merge_failed" -ne 0 ]; then
    rm -f "$tmp_output"
    return 1
  fi
  mv "$tmp_output" "$output"
}

# Bazel instruments local jars before the test starts. Its runner jar is used
# only for the matching offline JaCoCo runtime; ConsoleLauncher remains main.
# Quarkus's fixed default test ports (8081/8444) collide when Bazel runs test
# targets concurrently; let the OS pick free ones. jvm_flags come later on the
# command line, so a target can still pin a port.
TEST_JVM_ARGS=(
  "-Djava.util.logging.manager=org.jboss.logmanager.LogManager"
  "-Dquarkus.http.test-port=0"
  "-Dquarkus.http.test-ssl-port=0"
)
if [ "$TEST_KIND" = "integration" ]; then
  ARTIFACT_METADATA_DIR=$(mktemp -d "${TEST_TMPDIR:-/tmp}/quarkus-artifact.XXXXXX")
  {
    printf 'type=%s\n' "$ARTIFACT_TYPE"
    printf 'path=%s\n' "$ARTIFACT_PATH"
  } > "$ARTIFACT_METADATA_DIR/quarkus-artifact.properties"

  TEST_JVM_ARGS+=(
    "-Dbuild.output.directory=${ARTIFACT_METADATA_DIR}"
  )
  if [ "$ARTIFACT_TYPE" = "native" ]; then
    TEST_JVM_ARGS+=("-Dnative.image.path=${ARTIFACT_PATH}")
  fi
fi
COVERAGE_EXEC_FILE=""
if [ "$COVERAGE_ENABLED" = "true" ]; then
  COVERAGE_EXEC_FILE=$(mktemp "${TEST_TMPDIR:-/tmp}/quarkus-jacoco.XXXXXX")
  TEST_JVM_ARGS+=(
    "-Djacoco-agent.output=file"
    "-Djacoco-agent.append=false"
    "-Djacoco-agent.dumponexit=true"
    "-Djacoco-agent.destfile=${COVERAGE_EXEC_FILE}"
  )
  if [ "$QUARKUS_JACOCO_PRESENT" = "true" ]; then
    TEST_JVM_ARGS+=("-Dquarkus.jacoco.enabled=false")
  fi
elif [ "$QUARKUS_JACOCO_PRESENT" = "true" ]; then
  if [ -z "${TEST_UNDECLARED_OUTPUTS_DIR:-}" ]; then
    echo "ERROR: TEST_UNDECLARED_OUTPUTS_DIR is required for Quarkus JaCoCo reports" >&2
    exit 1
  fi
  mkdir -p "$TEST_UNDECLARED_OUTPUTS_DIR"
  TEST_JVM_ARGS+=(
    "-Dquarkus.jacoco.data-file=${TEST_UNDECLARED_OUTPUTS_DIR}/jacoco-quarkus.exec"
    "-Dquarkus.jacoco.report-location=${TEST_UNDECLARED_OUTPUTS_DIR}/jacoco-report"
  )
fi

# Use a JDK @argfile to avoid E2BIG on the classpath and integration root args.
# Values are double-quoted per JDK argfile syntax to handle paths with spaces;
# backslash and double-quote are escaped inside the quotes.
_argfile_escape() { tr -d '\n' | sed 's/\\/\\\\/g; s/"/\\"/g'; }

JAVA_ARGS_FILE=$(mktemp)
{
  printf '%s\n' "-cp"
  printf '"'
  if [ "$COVERAGE_ENABLED" = "true" ]; then
    printf '%s:' "$JACOCO_RUNNER" | _argfile_escape
  fi
  _argfile_escape < "$APP_CP_FILE"
  printf '"\n'
  if [ "$TEST_KIND" = "integration" ]; then
    printf '"'
    printf '%s' "-DOUTPUT_SOURCES_DIR="
    _argfile_escape < "$DIRECT_JARS_FILE"
    printf '"\n'
  elif [ -s "$MODEL_DIR/test-additional-app-roots.txt" ]; then
    printf '"-DOUTPUT_SOURCES_DIR='
    _argfile_escape < "$MODEL_DIR/test-additional-app-roots.txt"
    printf '"\n'
  fi
} > "$JAVA_ARGS_FILE"

"$JAVA" "@$JAVA_ARGS_FILE" \
  --add-opens=java.base/java.lang=ALL-UNNAMED \
  --add-opens=java.base/java.lang.invoke=ALL-UNNAMED \
  %{build_property_jvm_flags} \
  -Dquarkus-internal-test.serialized-app-model.path="$MODEL_DIR/test-app-model.dat" \
  -Dplatform.quarkus.native.builder-image=quay.io/quarkus/ubi9-quarkus-mandrel-builder-image:jdk-25@sha256:5f1a539d126a690fcc1212b8a59c39de454a7e768a8519979bc71bc737344384 \
  -Dquarkus.package.jar.type=fast-jar \
  "${TEST_JVM_ARGS[@]}" \
  %{jvm_flags} \
  org.junit.platform.console.ConsoleLauncher \
  $TEST_ARGS \
  --reports-dir="$REPORTS_DIR"
FINAL_EXIT=$?

rm -f "$JAVA_ARGS_FILE" "$APP_CP_FILE"

# Publish JUnit's real test suites to Bazel. A reporting failure can fail an
# otherwise successful test, but never replaces or hides a JUnit failure.
if [ -n "${XML_OUTPUT_FILE:-}" ] &&
    ! _write_bazel_test_xml "$XML_OUTPUT_FILE" "$REPORTS_DIR"; then
  echo "ERROR: Failed to write Bazel JUnit XML report" >&2
  if [ "$FINAL_EXIT" -eq 0 ]; then
    FINAL_EXIT=1
  fi
fi

# Format only successful test executions. Reporter failure turns an otherwise
# successful coverage test into a failure and never hides a failed test.
if [ "$FINAL_EXIT" -eq 0 ] && [ "$COVERAGE_ENABLED" = "true" ]; then
  if [ -z "${JAVA_COVERAGE_FILE:-}" ]; then
    echo "ERROR: JAVA_COVERAGE_FILE is not set during Bazel coverage" >&2
    FINAL_EXIT=1
  elif ! "$COVERAGE_REPORTER" \
      --execution-data "$COVERAGE_EXEC_FILE" \
      --output "$JAVA_COVERAGE_FILE" \
      --class-jars-file "$COVERAGE_JARS_FILE"; then
    echo "ERROR: Bazel JaCoCo LCOV reporting failed" >&2
    FINAL_EXIT=1
  fi
fi

rm -rf "$REPORTS_DIR"
rm -f "$DIRECT_JARS_FILE" "$COVERAGE_JARS_FILE"
if [ -n "$COVERAGE_EXEC_FILE" ]; then
  rm -f "$COVERAGE_EXEC_FILE"
fi
exit "$FINAL_EXIT"
