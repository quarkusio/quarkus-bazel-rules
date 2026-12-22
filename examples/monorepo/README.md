# monorepo

Ten small Quarkus services, a shared Java library, and a Go command-line tool
in one Bazel workspace. It shows two things:

- the cost of a build follows the size of the change, not the size of the
  repository;
- a Quarkus target and a Go target can share one `.proto` file.

## Project Structure

```
monorepo/
├── MODULE.bazel       # Quarkus, Maven, Go and Protocol Buffers setup
├── benchmark.sh       # Times the builds after changes of different sizes
├── common/            # Java library used by the ten services
├── contracts/         # item.proto, built for Quarkus and for Go
├── services/          # svc01 to svc10: a REST endpoint and a @QuarkusTest each
└── tools/cli/         # Go tool that uses the generated contract
```

The ten services are identical except for their name.

## Building and Testing

Unlike the other examples, this workspace uses the released `rules_quarkus`
2.0.0 from the Bazel Central Registry, with its prebuilt Quarkifier. You can
copy it out of this repository and it still works.

A Java 21+ JVM is needed on `JAVA_HOME` or `PATH`.

```shell
bazel build //services/...       # build the ten applications
bazel test //services/...        # run their tests
bazel run //services/svc01:svc01_dev  # start one of them in dev mode
bazel run //tools/cli            # run the Go tool
bazel build //contracts/...      # generate the Java and Go sides of the contract
```

## Measuring

```shell
./benchmark.sh
```

The script takes a few minutes. It runs `bazel clean`, edits two source files,
and restores them when it exits. It uses a temporary disk cache, and downloads
the dependencies before it starts measuring.

Each line shows the elapsed time and what Bazel had to run. Bazel prints the
output of cached actions again, so read the process counts, not the
"Running Quarkus augmentation" messages, to see what was really executed.

The services are tiny and there is no comparison with Maven or Gradle: the
numbers illustrate how the work grows with the change, they are not a
performance claim.
