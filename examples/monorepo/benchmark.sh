#!/usr/bin/env bash
# Measures how the build and test time follows the size of a change.
# It edits two source files and restores them when it exits. See README.md.
set -euo pipefail
cd "$(dirname "$0")"

service=services/svc01/src/main/java/org/acme/svc01/GreetingResource.java
shared=common/src/main/java/org/acme/common/Greetings.java
apps=()
for i in 01 02 03 04 05 06 07 08 09 10; do
    apps+=("//services/svc$i")
done

tmp=$(mktemp -d)
cp "$service" "$tmp/service"
cp "$shared" "$tmp/shared"
restore() {
    cp "$tmp/service" "$service"
    cp "$tmp/shared" "$shared"
}
trap 'restore; rm -rf "$tmp"' EXIT

# run <label> <bazel arguments>
run() {
    local label=$1 out time processes tests
    shift
    if ! out=$(bazel "$@" --disk_cache="$tmp/cache" --noshow_progress 2>&1); then
        echo "$out" >&2
        exit 1
    fi
    time=$(grep -o 'Elapsed time: [0-9.]*s' <<<"$out" | cut -d' ' -f3)
    processes=$(sed -n 's/^INFO: \([0-9]* process.*\)$/\1/p' <<<"$out")
    tests=$(grep '^Executed' <<<"$out" || true)
    printf '%-32s %8s  %s %s\n' "$label" "$time" "$processes" "$tests"
}

# Download the dependencies and start the server, so that they are not measured.
bazel build --nobuild //services/... >/dev/null 2>&1
bazel fetch //services/... >/dev/null 2>&1

bazel clean >/dev/null 2>&1
run "everything" build "${apps[@]}"
run "nothing" build "${apps[@]}"

sed 's/"svc01"/"svc01 changed"/' "$tmp/service" >"$service"
run "one service" build "${apps[@]}"
restore

sed 's/"Hello from "/"Hello again from "/' "$tmp/shared" >"$shared"
run "the shared library" build "${apps[@]}"
restore

bazel clean >/dev/null 2>&1
run "nothing, clean + disk cache" build "${apps[@]}"

run "tests: first run" test //services/...
run "tests: nothing changed" test //services/...
sed 's/String hello()/String hi()/' "$tmp/service" >"$service"
run "tests: one service changed" test //services/...
