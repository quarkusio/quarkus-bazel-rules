"Supported Quarkus versions and quarkifier release coordinates."

# Dict mapping minor version → supported patch version.
# The quarkifier is compiled against each minor version's APIs independently.
# Users MUST use one of these exact versions.
SUPPORTED_VERSIONS = {
    "4.0": "4.0.2.1",
}

# Maven coordinates (groupId:artifactId) excluded from every Coursier fetch the
# module extension runs, keyed by minor version like SUPPORTED_VERSIONS.
#
# Only for upstream POM defects that Maven tolerates but Coursier does not.
# Applications need the same entries in their maven.install(excluded_artifacts
# = [...]) so the lock and the rules' resolution agree. Remove an entry once
# the upstream POM is fixed.
#
# 4.0: jakarta.enterprise:jakarta.enterprise.cdi-parent:5.0.0 relocates to the
# non-existent jakarta.cdi:jakarta.cdi.parent (the real parent is
# jakarta.cdi:jakarta.cdi-parent). Maven ignores relocations on parent POMs;
# Coursier follows it and fails. Both coordinates below are CDI 4 names that
# the Quarkus 4 BOM manages at 5.0.0 only so that they relocate to
# jakarta.cdi:jakarta.cdi-api and jakarta.cdi:jakarta.cdi-lang-model-api, which
# Quarkus already depends on directly. Excluding them yields the same classpath.
COURSIER_EXCLUSIONS = {
    "4.0": [
        "jakarta.enterprise:jakarta.enterprise.cdi-api",
        "jakarta.enterprise:jakarta.enterprise.lang-model",
    ],
}

# Version of rules_quarkus itself — must match the version in MODULE.bazel.
# Updated automatically by the release process (release_prep.sh).
_RULES_VERSION = "$Format:%(describe:tags=true)$"

RULES_VERSION = "0.0.0" if _RULES_VERSION.startswith("$Format") else _RULES_VERSION.replace("v", "", 1)

# GitHub repository for downloading the quarkifier deploy jar from releases.
GITHUB_OWNER = "quarkusio"
GITHUB_REPO = "quarkus-bazel-rules"

# SHA-256 checksums of the per-minor quarkifier release jars, keyed by minor
# version (e.g. "4.0").
#
# Intentionally EMPTY in the git tree: the jar hashes only exist once the
# release workflow has built the jars. release_prep.sh builds them, computes
# the checksums, and patches this map into the copy of this file that ships
# inside the release source archive — so the released tarball deliberately
# differs from `git archive <tag>` on this one declaration (same idea as the
# export-subst RULES_VERSION above). The BCR integrity of the archive then
# transitively pins the jars.
#
# When the map is empty (git checkout, or a custom quarkifier_url without
# quarkus.toolchain(quarkifier_sha256 = ...)), the download is unverified and
# the module extension prints the hash to pin.
#
# The exact line `QUARKIFIER_SHA256 = {}` is the patch anchor for
# release_prep.sh — do not reformat it.
QUARKIFIER_SHA256 = {}

# Maven Central URL for Coursier-based deployment artifact resolution.
MAVEN_CENTRAL = "https://repo1.maven.org/maven2"

# Default builder image for container-based native compilation, pinned by
# manifest-list digest (covers amd64 + aarch64). A bare tag is a mutable
# pointer: the same Bazel action key could silently produce binaries with
# different GraalVM versions over time or across machines — poisoning shared
# remote caches. The digest makes the action key honest; bumping the
# toolchain is an explicit change here (Renovate understands tag@digest).
DEFAULT_NATIVE_BUILDER_IMAGE = "quay.io/quarkus/ubi9-quarkus-mandrel-builder-image:jdk-25@sha256:5f1a539d126a690fcc1212b8a59c39de454a7e768a8519979bc71bc737344384"

# Coursier fat JAR, pinned for reproducible deployment artifact resolution.
COURSIER_VERSION = "2.1.24"
COURSIER_URL = "https://github.com/coursier/coursier/releases/download/v{v}/coursier.jar".format(v = COURSIER_VERSION)
COURSIER_SHA256 = "8c724dc204534353ea8263ba0af624979658f7ab62395f35b04f03ce5714f330"
