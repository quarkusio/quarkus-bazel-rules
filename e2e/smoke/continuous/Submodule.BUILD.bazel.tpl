load("@rules_java//java:java_library.bzl", "java_library")
load("@quarkus//:defs.bzl", "quarkus_test")

java_library(
    name = "lib",
    srcs = ["SubmoduleService.java"],
    visibility = ["//visibility:public"],
    deps = [
        "@smoke_maven//:io_quarkus_quarkus_arc",
        "@smoke_maven//:jakarta_enterprise_jakarta_enterprise_cdi_api",
    ],
)

java_library(
    name = "tests",
    testonly = True,
    srcs = glob(["src/test/java/**/*.java"]),
    visibility = ["//visibility:public"],
    deps = [
        ":lib",
        "@smoke_maven//:io_quarkus_quarkus_junit",
        "@smoke_maven//:jakarta_inject_jakarta_inject_api",
        "@smoke_maven//:org_junit_jupiter_junit_jupiter_api",
    ],
)

# Its own package, selected independently from the application test's selectors.
quarkus_test(
    name = "test",
    test_packages = ["submodule"],
    deps = [":tests"],
    visibility = ["//visibility:public"],
)

# No selectors: aggregating it with a selective target must fail analysis.
quarkus_test(
    name = "unselected_test",
    deps = [":tests"],
    visibility = ["//visibility:public"],
)
