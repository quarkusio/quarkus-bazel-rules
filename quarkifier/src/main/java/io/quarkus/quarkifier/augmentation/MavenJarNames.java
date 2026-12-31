package io.quarkus.quarkifier.augmentation;

import io.quarkus.quarkifier.model.transport.BazelApplicationModel;
import io.quarkus.quarkifier.model.transport.BazelApplicationModel.Node;
import io.quarkus.quarkifier.model.transport.BazelApplicationModel.NodeKind;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/**
 * Presents external jars to Quarkus under their Maven file names.
 *
 * <p>Quarkus names each packaged library {@code <groupId>.<file name>}. rules_jvm_external stamps
 * jars into {@code processed_<file name>}, a prefix that would otherwise end up in every package
 * layout. Fixing the names before augmentation leaves Quarkus the only writer of the package, so
 * its class-loading decisions, metadata, and AOT archives stay valid.
 */
final class MavenJarNames {

  private static final String PROCESSED_PREFIX = "processed_";

  private MavenJarNames() {}

  /**
   * Links every stamped external jar below {@code linkDir} and returns a model that refers to the
   * links. All other paths are unchanged.
   */
  static BazelApplicationModel link(BazelApplicationModel model, Path linkDir) throws IOException {
    List<Node> nodes = new ArrayList<>(model.nodes().size());
    for (Node node : model.nodes()) {
      nodes.add(isExternal(node) ? linkNode(node, linkDir) : node);
    }
    return new BazelApplicationModel(
        model.schemaVersion(),
        model.producer(),
        model.quarkusVersion(),
        model.mode(),
        model.applicationId(),
        nodes,
        model.workspaceModules(),
        model.platform());
  }

  private static boolean isExternal(Node node) {
    return node.kind() == NodeKind.MAVEN || node.kind() == NodeKind.DEPLOYMENT;
  }

  private static Node linkNode(Node node, Path linkDir) throws IOException {
    List<String> paths = new ArrayList<>(node.paths().size());
    for (String path : node.paths()) {
      paths.add(linkJar(node, path, linkDir));
    }
    return new Node(
        node.id(),
        node.kind(),
        node.coordinates(),
        paths,
        node.dependencies(),
        node.classpath(),
        node.workspaceModuleId(),
        node.bazelLabel());
  }

  private static String linkJar(Node node, String path, Path linkDir) throws IOException {
    Path jar = Path.of(path);
    String fileName = jar.getFileName().toString();
    if (!fileName.startsWith(PROCESSED_PREFIX)) {
      return path;
    }
    // Coordinates are unique in the model, so the directory cannot collide.
    var coordinates = node.coordinates();
    Path directory =
        linkDir
            .resolve(coordinates.groupId())
            .resolve(coordinates.artifactId())
            .resolve(coordinates.version() + "-" + coordinates.classifier());
    Files.createDirectories(directory);
    Path link = directory.resolve(fileName.substring(PROCESSED_PREFIX.length()));
    Files.createSymbolicLink(link, jar.toAbsolutePath());
    return link.toString();
  }
}
