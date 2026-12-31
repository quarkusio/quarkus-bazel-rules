# Native Image Compilation

Build GraalVM native binaries from your Quarkus application using Bazel. Native executables start in milliseconds and use a fraction of the memory compared to JVM mode.

## Overview

The `native=True` flag on `quarkus_app` creates a `<name>_native` target that produces a native binary. Under the hood, this uses a two-action pipeline:

1. **Quarkifier NATIVE augmentation** — runs the Quarkus build API with `quarkus.native.sources-only=true` to produce a native-sources directory (runner jar, lib/, native-image.args)
2. **native-image compilation** — invokes GraalVM's `native-image` tool via the `rules_graalvm` toolchain using the args file from step 1

## Prerequisites

- **Bazel 7+, 8+, or 9+** with Bzlmod enabled
- **Java 21+**
- **`rules_graalvm`** with a GraalVM distribution registered (provides the `native-image` binary)
- **C compiler** — provided automatically by Bazel's CC toolchain (Xcode on macOS, gcc on Linux)

## Setup

### 1. Add rules_graalvm to MODULE.bazel

Quarkus 4.0 targets GraalVM 25 and rejects older releases. Use `rules_graalvm`
0.12.0 or newer: earlier releases do not ship GraalVM 25. This is the
configuration `examples/native_image` uses:

```starlark
bazel_dep(name = "rules_graalvm", version = "0.12.0")

gvm = use_extension("@rules_graalvm//:extensions.bzl", "graalvm")
gvm.graalvm(
    name = "graalvm",
    distribution = "ce",
    java_version = "25",
    version = "25.0.3",
)
use_repo(gvm, "graalvm")

register_toolchains("@graalvm//:jvm", "@graalvm//:sdk")
```

### 2. Add native=True to your quarkus_app

```starlark
load("@quarkus//:defs.bzl", "quarkus_app")

java_library(
    name = "lib",
    srcs = glob(["src/main/java/**/*.java"]),
    resources = glob(["src/main/resources/**/*"]),
    deps = [
        "@maven//:io_quarkus_quarkus_arc",
        "@maven//:io_quarkus_quarkus_rest",
        "@maven//:jakarta_ws_rs_jakarta_ws_rs_api",
    ],
)

quarkus_app(
    name = "my_app",
    native = True,
    version = "1.0.0",
    deps = [":lib"],
)
```

This creates three targets:
- `:my_app` — JVM Fast_Jar (production)
- `:my_app_dev` — Dev mode with hot-reload
- `:my_app_native` — Native binary

## Usage

```bash
# Build the native binary
bazel build //:my_app_native

# Run the native binary
bazel run //:my_app_native

# The JVM target still works as before
bazel run //:my_app
```

## Test the Native Executable

Point `quarkus_integration_test` at the generated native target to run
`@QuarkusIntegrationTest` against the executable:

```starlark
load("@quarkus//:defs.bzl", "quarkus_integration_test")

quarkus_integration_test(
    name = "native_integration_test",
    app = ":my_app_native",
    deps = [":test_lib"],
)
```

```bash
bazel test //:native_integration_test
```

The test dependency closure must include the application library. Native
integration tests are typically tagged `manual` because compiling the
executable is expensive. A binary produced with
`native_container_build=True` is Linux-only, so its integration test must run
on a compatible Linux test host.

## How It Works

### Action 1: QuarkusNativeAugmentation

The quarkifier runs in NATIVE mode, which sets:
- `quarkus.native.enabled=true`
- `quarkus.native.sources-only=true`

This triggers Quarkus's native-sources-only build path, producing:

```text
<name>-native-sources/
└── native-sources/
    ├── <name>-runner.jar          # Thin runner jar with all augmented bytecode
    ├── lib/                        # All dependency jars
    ├── native-image.args           # CLI arguments for native-image
    └── graalvm.version             # Expected GraalVM version
```

### Action 2: NativeImage

Invokes `native-image` from the `rules_graalvm` toolchain with:
- The `native-image.args` file produced by Action 1
- `-H:CCompilerPath=<path>` pointing to Bazel's CC toolchain compiler
- `-o <output>` to write the binary to Bazel's declared output path

The C compiler comes from Bazel's CC toolchain; the action does not use
`use_default_shell_env`. `native-image` gets a `PATH` made of the compiler's
directory plus any `PATH` the CC toolchain declares, so the compiler can find
its linker and assembler (needed on Linux).

## GraalVM Version Compatibility

For Quarkus 4.0.2.1, use GraalVM CE 25.1.3. The toolchain in
[Setup](#1-add-rules_graalvm-to-modulebazel) selects this distribution with
`distribution = "ce"`, `java_version = "25"`, and `version = "25.0.3"`.
From `examples/native_image`, run `bazel build //:native_image_native` to
produce the host executable, or `bazel test //:native_integration_test` to
build and exercise it. Only the integration test is tagged `manual`;
`bazel build //...` also builds the host executable.

GraalVM CE 25.0.1 and 25.0.2, and Oracle GraalVM 25.0.4, fail in Quarkus's
generated feature with a missing `registerBuildTimeIndyIncludeList` method
([quarkusio/quarkus#58350](https://github.com/quarkusio/quarkus/issues/58350)).
Container compilation uses the pinned Mandrel builder image and produces a
Linux executable.

Quarkus 4 writes `native-sources/native-image.args` with every argument
double-quoted, so paths with spaces survive. The native rules replace the
quoted output name with Bazel's output path and fail if it is missing. The
Quarkifier preserves argument escapes and extends native metadata exclusion
patterns to cover Bazel-stamped jars. This lets Quarkus keep Brotli optional.

## Unsupported native settings

Quarkus prepares the sources and Bazel runs `native-image` in a separate action.
Settings that Quarkus applies while running `native-image` itself have no effect,
so the build fails when `build_properties` contains one of them:

- `quarkus.native.agent-configuration-apply`
- `quarkus.native.compression.*`
- `quarkus.native.container-runtime-options`
- `quarkus.native.pie`
- `quarkus.native.reuse-existing`

The same settings in `application.properties` are ignored without an error. Pass
extra `native-image` flags with `quarkus.native.additional-build-args`.

## Troubleshooting

### `native-image` not found / toolchain resolution error

Ensure you have `register_toolchains("@graalvm//:jvm", "@graalvm//:sdk")` in your `MODULE.bazel` and that the `gvm.graalvm()` extension is configured.

### Class initialization errors

These typically indicate a GraalVM version mismatch. Quarkus generates `native-image.args` targeting a specific GraalVM version. Check `graalvm.version` in the build output and ensure your registered GraalVM matches.

### `cc` not found

The rule uses Bazel's CC toolchain (`-H:CCompilerPath`). On macOS, ensure Xcode command line tools are installed (`xcode-select --install`). On Linux, ensure `gcc` or `clang` is available.

### Build takes a long time

Native image compilation is CPU and memory intensive (typically 1-3 minutes, using 2-8GB RAM). Bazel caches the result — subsequent builds with unchanged sources skip the native-image step entirely.

## Provider: QuarkusNativeInfo

The `<name>_native` target provides `QuarkusNativeInfo` with:

| Field | Type | Description |
|-------|------|-------------|
| `native_sources_dir` | Directory | The native-sources output from augmentation |
| `binary` | File | The compiled native binary |
| `application_classpath` | Depset | Runtime classpath jars |
| `quarkus_version` | String | Quarkus version used |


## Container-Based Native Compilation

As an alternative to installing GraalVM locally, you can build native binaries inside a Docker/Podman container using the Mandrel builder image. This is especially useful for:

- **Cross-compilation from macOS to Linux** — produce Linux binaries on a Mac
- **CI environments** — no GraalVM installation needed, just Docker
- **Reproducibility** — the builder image pins the exact GraalVM/Mandrel version

### Setup

No `rules_graalvm` needed. Just Docker or Podman on the host.

```starlark
quarkus_app(
    name = "my_app",
    native_container_build = True,
    version = "1.0.0",
    deps = [":lib"],
)
```

```bash
bazel build //:my_app_native
# Produces: bazel-bin/my_app_native (Linux ELF binary)
```

### Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `native_container_build` | `False` | Enable container-based native compilation |
| `native_container_runtime` | `"auto"` | Container runtime: `"auto"`, `"docker"`, or `"podman"` |
| `native_builder_image` | `quay.io/quarkus/ubi9-quarkus-mandrel-builder-image:jdk-25@sha256:…` | Builder image containing `native-image`, pinned by digest |

### Builder Image Pinning

The default builder image is pinned by **manifest digest** (`image:tag@sha256:...`),
and custom `native_builder_image` values should be too. A bare tag is a mutable
pointer: when the tag moves to a new Mandrel release, machines with different pull
dates produce different binaries under the *same* Bazel action key — and whichever
uploads first wins in a shared remote cache. With a digest, updating the toolchain
is an explicit, reviewable change (Renovate understands the `tag@digest` form).
The build logs the resolved digest after each container compilation for provenance.

### Container Runtime Auto-Detection

When `native_container_runtime="auto"` (the default), the rule detects the available runtime:

1. Tries `docker --version` — if output contains "Docker version", uses Docker
2. If `docker` is actually Podman aliased (output contains "podman"), uses Podman
3. Falls back to `podman --version`
4. Fails with a clear error if neither is found

### Mutual Exclusion

You cannot set both `native=True` and `native_container_build=True` on the same target. Choose one:

- `native=True` — host-based compilation via `rules_graalvm` (requires GraalVM + CC toolchain)
- `native_container_build=True` — container-based compilation via Docker/Podman (requires container runtime)

### Non-Linux Warning

When building on macOS or Windows, the rule prints a warning:

```text
WARNING: native_container_build produces a Linux binary. It will not run on this Darwin host.
```

The binary is always a Linux executable (matching the container's architecture). Deploy it to a Linux environment or package it into a container image.

### Custom Builder Image

Override the default Mandrel image:

```starlark
quarkus_app(
    name = "my_app",
    native_container_build = True,
    native_builder_image = "quay.io/quarkus/ubi9-quarkus-graalvmce-builder-image:jdk-25@sha256:<digest>",
    deps = [":lib"],
)
```
