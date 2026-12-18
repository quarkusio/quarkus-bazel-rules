# Bazel Rules for Quarkus

[![CI](https://github.com/quarkusio/quarkus-bazel-rules/actions/workflows/ci.yaml/badge.svg?branch=main&event=push)](https://github.com/quarkusio/quarkus-bazel-rules/actions/workflows/ci.yaml)
[![Release](https://img.shields.io/github/v/release/quarkusio/quarkus-bazel-rules?label=Release)](https://github.com/quarkusio/quarkus-bazel-rules/releases/latest)

Bazel rules for building and running [Quarkus](https://quarkus.io/) applications. Supports `quarkus_app` (Fast JAR, Uber JAR, mutable JAR, legacy JAR, AOT JAR, and native executables), hermetic build-time configuration, extension-driven Java code generation, dev mode with hot-reload, `quarkus_test` (`@QuarkusTest`), `quarkus_integration_test` (`@QuarkusIntegrationTest`), and `quarkus_extension_runtime` (building, using, and publishing custom Quarkus extensions — see [Building Quarkus Extensions](docs/extensions.md) and [`examples/demo_extension`](examples/demo_extension)).

## Installation

See install instructions on the [release page](https://github.com/quarkusio/quarkus-bazel-rules/releases).

Add to your `MODULE.bazel`:

```starlark
bazel_dep(name = "rules_quarkus", version = "<VERSION>")
```

## Usage

```starlark
load(
    "@quarkus//:defs.bzl",
    "quarkus_app",
    "quarkus_integration_test",
    "quarkus_java_library",
    "quarkus_test",
)

quarkus_java_library(
    name = "lib",
    srcs = glob(["src/main/java/**/*.java"]),
    codegen_srcs = glob(["src/main/proto/**/*.proto"]),
    deps = [
        "@maven//:com_google_protobuf_protobuf_java",
        "@maven//:io_quarkus_quarkus_grpc",
    ],
)

quarkus_app(
    name = "app",
    continuous_test = ":test",
    package_type = "fast-jar",  # default; see docs for every JVM layout
    version = "1.0.0-SNAPSHOT",
    deps = [":lib"],
)

quarkus_test(
    name = "test",
    deps = [":test_lib"],
)

quarkus_integration_test(
    name = "integration_test",
    app = ":app",
    deps = [":test_lib"],
)
```

```bash
bazel run //:app       # Production mode
bazel run //:app_dev   # Dev mode (hot-reload + Dev UI continuous testing)
bazel run //:app_test  # Console-only continuous testing
bazel test //:test     # @QuarkusTest
bazel test //:integration_test # @QuarkusIntegrationTest against the selected package
bazel coverage //:test # Bazel LCOV coverage
```

Integration tests included in a broader `bazel coverage` command run
uninstrumented and do not prevent supported `quarkus_test` targets from
producing LCOV.

See the [Getting Started guide](docs/getting-started.md) for full setup instructions.

## Supported Versions

- **Quarkus**: `4.0.2.1`
- **Bazel**: 7+, 8+, or 9+
- **Java**: 21+
- **Mode**: Bzlmod only (WORKSPACE not supported)

> **Important**: You must use one of the exact supported versions listed above. Quarkus bytecode generated during augmentation is tightly coupled to the exact patch version — even within the same minor, runtime incompatibilities can occur.

### Release lines

| rules_quarkus | Quarkus | Java | Branch | Status |
|---|---|---|---|---|
| 2.x | `4.0.2.1` | 21+ | `main` | Active development |
| 1.0.x | `3.33.4.2` (LTS), `3.40.1.2` (LTS) | 17+ | [`1.0`](https://github.com/quarkusio/quarkus-bazel-rules/tree/1.0) | Bug fixes and LTS patch bumps until the Quarkus 3.33 and 3.40 LTS end of life |

Quarkus 3.x applications stay on rules_quarkus 1.0.x. See the
[2.0 migration guide](docs/migrations/migration-2.0.md) to move to Quarkus 4.

## Documentation

- [Getting Started](docs/getting-started.md)
- [Building Quarkus Extensions](docs/extensions.md)
- [Native Image](docs/native-image.md)
- [Architecture](docs/architecture.md)
- [Developer Guide](docs/developer-guide.md)
- [Dev Mode](docs/dev-mode.md)
- [Code Generation](docs/code-generation.md)
- [Quarkifier](docs/quarkifier.md)

## License

See [LICENSE](LICENSE).
