package io.quarkus.quarkifier.augmentation;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import io.quarkus.bootstrap.model.ApplicationModelBuilder;
import io.quarkus.maven.dependency.ResolvedDependencyBuilder;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.regex.Pattern;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

class NativeSourcesAssemblerTest {

  @TempDir Path tempDir;

  @Test
  void relocatesPathsWithSpacesAndKeepsOtherArgumentsVerbatim() {
    Path nativeSources = tempDir.resolve("native sources");
    String prefix = nativeSources.toAbsolutePath().toString().replace('\\', '/');
    String property = "\"-Dexample.regex=path\\\\.zip\"";
    String args = "\"-jar\" \"" + prefix + "/app-runner.jar\" " + property;

    assertEquals(
        "\"-jar\" \"app-runner.jar\" " + property,
        NativeSourcesAssembler.rewriteClasspathEntries(args, nativeSources));
  }

  @Test
  void preservesExclusionEscapesAndMatchesPackagedBazelJars() throws IOException {
    Path nativeSources = tempDir.resolve("native-sources");
    Path lib = Files.createDirectories(nativeSources.resolve("lib"));
    Files.createFile(nativeSources.resolve("app-runner.jar"));
    Files.writeString(nativeSources.resolve("graalvm.version"), "25.0.4");
    Files.createFile(lib.resolve("io.netty.processed_netty-codec-http-4.2.jar"));
    Files.createFile(lib.resolve("modified-io.netty.processed_netty-codec-http-4.2.jar"));
    Files.createFile(lib.resolve("io.example.processed_netty-codec-http-4.2.jar"));

    String resource = "\"/META-INF/native-image/io\\\\.netty/reflect-config\\\\.json\"";
    Path args = nativeSources.resolve("native-image.args");
    Files.writeString(
        args,
        "\"--exclude-config\" \"io\\\\.netty\\\\.netty-codec.*\" "
            + resource
            + "\n\"--exclude-config\" \"other\\\\.group\" "
            + resource);

    var model = new ApplicationModelBuilder();
    model.setAppArtifact(dependency("com.example", "app"));
    model.addDependency(dependency("io.netty", "netty-codec-http"));
    model.addDependency(dependency("io.example", "netty-codec-http"));
    var applicationModel = model.build();

    NativeSourcesAssembler.assemble(tempDir, applicationModel);
    String rewritten = Files.readString(args);
    var lines = rewritten.lines().toList();
    assertTrue(lines.getFirst().endsWith(resource));
    assertEquals("\"--exclude-config\" \"other\\\\.group\" " + resource, lines.getLast());

    String quotedSelector = lines.getFirst().split(" ", 3)[1];
    Pattern selector =
        Pattern.compile(
            quotedSelector.substring(1, quotedSelector.length() - 1).translateEscapes());
    assertTrue(selector.matcher("/lib/io.netty.netty-codec-http-4.2.jar").find());
    assertTrue(selector.matcher("/lib/io.netty.processed_netty-codec-http-4.2.jar").find());
    assertTrue(
        selector.matcher("/lib/modified-io.netty.processed_netty-codec-http-4.2.jar").find());
    assertFalse(selector.matcher("/lib/io.example.processed_netty-codec-http-4.2.jar").find());

    NativeSourcesAssembler.assemble(tempDir, applicationModel);
    assertEquals(rewritten, Files.readString(args));
  }

  private ResolvedDependencyBuilder dependency(String groupId, String artifactId) {
    return ResolvedDependencyBuilder.newInstance()
        .setGroupId(groupId)
        .setArtifactId(artifactId)
        .setVersion("4.2")
        .setType("jar")
        .setRuntimeCp()
        .setResolvedPath(tempDir.resolve("processed_" + artifactId + "-4.2.jar"));
  }
}
