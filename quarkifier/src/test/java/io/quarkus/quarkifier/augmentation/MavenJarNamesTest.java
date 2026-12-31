package io.quarkus.quarkifier.augmentation;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;

import io.quarkus.quarkifier.model.transport.BazelApplicationModel;
import io.quarkus.quarkifier.model.transport.BazelApplicationModel.ArtifactCoordinates;
import io.quarkus.quarkifier.model.transport.BazelApplicationModel.ClasspathFacts;
import io.quarkus.quarkifier.model.transport.BazelApplicationModel.Node;
import io.quarkus.quarkifier.model.transport.BazelApplicationModel.NodeKind;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

/** Unit tests for {@link MavenJarNames}. */
class MavenJarNamesTest {

  @TempDir Path tempDir;

  @Test
  void link_presentsStampedJarUnderItsMavenName() throws IOException {
    Path jar = Files.writeString(tempDir.resolve("processed_netty-common-4.2.jar"), "content");

    Path linked = linkSingle(node(NodeKind.MAVEN, "io.netty", "netty-common", "", jar.toString()));

    assertEquals("netty-common-4.2.jar", linked.getFileName().toString());
    assertEquals("content", Files.readString(linked));
  }

  @Test
  void link_keepsVariantsOfOneArtifactApart() throws IOException {
    Path first = Files.createDirectories(tempDir.resolve("a")).resolve("processed_x-1.jar");
    Path second = Files.createDirectories(tempDir.resolve("b")).resolve("processed_x-1.jar");
    Files.writeString(first, "first");
    Files.writeString(second, "second");

    var linked =
        MavenJarNames.link(
            model(
                node(NodeKind.MAVEN, "org.one", "x", "", first.toString()),
                node(NodeKind.MAVEN, "org.two", "x", "", second.toString()),
                node(NodeKind.MAVEN, "org.one", "x", "tests", second.toString())),
            tempDir.resolve("links"));

    assertEquals(
        List.of("first", "second", "second"),
        List.of(read(linked, 0), read(linked, 1), read(linked, 2)));
  }

  @Test
  void link_leavesOtherPathsUntouched() throws IOException {
    Path links = tempDir.resolve("links");
    var model =
        model(
            node(NodeKind.DEPLOYMENT, "io.quarkus", "arc-deployment", "", "jars/arc-1.jar"),
            // A workspace jar is also an application root, so both must keep the same path.
            node(NodeKind.WORKSPACE, "bazel.workspace", "lib", "", "bin/processed_lib.jar"));

    assertEquals(model, MavenJarNames.link(model, links));
    assertFalse(Files.exists(links));
  }

  private Path linkSingle(Node node) throws IOException {
    var linked = MavenJarNames.link(model(node), tempDir.resolve("links"));
    return Path.of(linked.nodes().get(0).paths().get(0));
  }

  private static String read(BazelApplicationModel model, int node) throws IOException {
    return Files.readString(Path.of(model.nodes().get(node).paths().get(0)));
  }

  private static BazelApplicationModel model(Node... nodes) {
    return new BazelApplicationModel(
        BazelApplicationModel.SCHEMA_VERSION,
        new BazelApplicationModel.Producer("test", "1"),
        "1",
        BazelApplicationModel.Mode.NORMAL,
        "app",
        List.of(nodes),
        List.of(),
        new BazelApplicationModel.Platform(List.of(), Map.of(), List.of()));
  }

  private static Node node(
      NodeKind kind, String groupId, String artifactId, String classifier, String path) {
    return new Node(
        groupId + ":" + artifactId + ":" + classifier,
        kind,
        new ArtifactCoordinates(groupId, artifactId, classifier, "jar", "1"),
        List.of(path),
        List.of(),
        new ClasspathFacts(false, true, true, false, false, false, false),
        null,
        null);
  }
}
