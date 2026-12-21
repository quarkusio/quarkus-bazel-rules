package io.quarkus.quarkifier.augmentation;

import static io.quarkus.runtime.util.CommandLineQuoting.quoteForArgumentFile;

import io.quarkus.bootstrap.model.ApplicationModel;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import org.jboss.logging.Logger;

/**
 * Post-processes Quarkus native-sources augmentation output into a well-structured directory
 * suitable for a subsequent {@code native-image} invocation.
 *
 * <p>Output structure:
 *
 * <pre>
 *   output-dir/
 *   └── native-sources/
 *       ├── {app-name}-runner.jar       (thin runner jar)
 *       ├── lib/                         (dependency jars)
 *       ├── native-image.args            (CLI args for native-image)
 *       └── graalvm.version              (required GraalVM version)
 * </pre>
 */
public final class NativeSourcesAssembler {

  private static final String NATIVE_IMAGE_ARGS = "native-image.args";
  private static final String PROCESSED_PREFIX = "processed_";
  // Quarkus 4 serializes each argument in double quotes, with backslash escapes.
  private static final Pattern EXCLUDE_CONFIG_JAR =
      Pattern.compile("(\"--exclude-config\"\\s+)\"((?:\\\\.|[^\"\\\\])*)\"");
  private static final Logger LOGGER = Logger.getLogger(NativeSourcesAssembler.class);

  private NativeSourcesAssembler() {}

  /**
   * Validates and normalizes the native-sources output directory produced by Quarkus augmentation.
   *
   * <p>Ensures that all required files exist and that classpath entries in {@code
   * native-image.args} are relative to the native-sources directory (Bazel sandbox compatibility).
   *
   * @param outputDir the quarkifier output directory (contains raw augmentation output)
   * @param appModel the model used by Quarkus to name and package runtime jars
   * @return path to the native-sources subdirectory
   * @throws IOException if required files are missing or file operations fail
   */
  public static Path assemble(Path outputDir, ApplicationModel appModel) throws IOException {
    Path nativeSources = findNativeSourcesDir(outputDir);
    if (nativeSources == null) {
      throw new IOException("native-sources directory not found in " + outputDir);
    }

    // Validate required files
    Path argsFile = nativeSources.resolve(NATIVE_IMAGE_ARGS);
    if (!Files.exists(argsFile)) {
      throw new IOException(NATIVE_IMAGE_ARGS + " not found in " + nativeSources);
    }

    Path versionFile = nativeSources.resolve("graalvm.version");
    if (!Files.exists(versionFile)) {
      throw new IOException("graalvm.version not found in " + nativeSources);
    }

    Path libDir = nativeSources.resolve("lib");
    if (!Files.isDirectory(libDir)) {
      throw new IOException("lib/ directory not found in " + nativeSources);
    }
    try (Stream<Path> files = Files.list(nativeSources)) {
      boolean hasRunnerJar =
          files.anyMatch(
              p -> Files.isRegularFile(p) && p.getFileName().toString().endsWith("-runner.jar"));
      if (!hasRunnerJar) {
        throw new IOException("runner jar (*-runner.jar) not found in " + nativeSources);
      }
    }

    LOGGER.infof("Native sources validated at: %s", nativeSources);
    LOGGER.infof("GraalVM version: %s", Files.readString(versionFile).strip());

    String argsContent = Files.readString(argsFile);
    String relocated = rewriteClasspathEntries(argsContent, nativeSources);
    Files.writeString(
        argsFile, translateJarExclusions(relocated, processedJarNames(libDir, appModel)));

    return nativeSources;
  }

  /**
   * Locates the native-sources directory within the output directory tree.
   *
   * <p>Quarkus places native-sources under {@code {baseName}-native-image-source-jar/} when using
   * the sources-only mode. We search for a directory containing {@code native-image.args}.
   */
  private static Path findNativeSourcesDir(Path outputDir) throws IOException {
    // Direct child: output-dir/native-sources/
    Path direct = outputDir.resolve("native-sources");
    if (Files.isDirectory(direct) && Files.exists(direct.resolve(NATIVE_IMAGE_ARGS))) {
      return direct;
    }

    // Search one level deep for a directory containing native-image.args
    try (Stream<Path> children = Files.list(outputDir)) {
      for (Path child : children.toList()) {
        if (Files.isDirectory(child)) {
          Path argsFile = child.resolve(NATIVE_IMAGE_ARGS);
          if (Files.exists(argsFile)) {
            return child;
          }
          // Also check nested: child/native-sources/ pattern
          Path nested = child.resolve("native-sources");
          if (Files.isDirectory(nested) && Files.exists(nested.resolve(NATIVE_IMAGE_ARGS))) {
            return nested;
          }
        }
      }
    }

    return null;
  }

  /**
   * Rewrites classpath entries in native-image.args to be relative to the native-sources directory.
   *
   * <p>Quarkus in sources-only mode already produces relative paths, but we normalize to ensure
   * Bazel sandbox compatibility. This operation is idempotent.
   */
  static String rewriteClasspathEntries(String args, Path baseDir) {
    String prefix = baseDir.toAbsolutePath() + File.separator;
    String portablePrefix = prefix.replace('\\', '/');
    return args.replace(escapeArgumentFragment(prefix), "")
        .replace(escapeArgumentFragment(portablePrefix), "");
  }

  private static String escapeArgumentFragment(String value) {
    String quoted = quoteForArgumentFile(value);
    return quoted.substring(1, quoted.length() - 1);
  }

  /** Maps packaged Bazel filenames to the equivalent Maven names used by extension selectors. */
  private static Map<String, String> processedJarNames(Path libDir, ApplicationModel appModel) {
    Map<String, String> names = new TreeMap<>();
    for (var dependency : appModel.getRuntimeDependencies()) {
      for (Path path : dependency.getResolvedPaths()) {
        String fileName = path.getFileName().toString();
        if (!fileName.startsWith(PROCESSED_PREFIX) || !fileName.endsWith(".jar")) {
          continue;
        }
        for (String prefix : List.of("", "modified-")) {
          String groupPrefix = prefix + dependency.getGroupId() + ".";
          String packagedName = groupPrefix + fileName;
          if (Files.isRegularFile(libDir.resolve(packagedName))) {
            names.put(packagedName, groupPrefix + fileName.substring(PROCESSED_PREFIX.length()));
          }
        }
      }
    }
    return names;
  }

  /** Retains each original selector and adds exact matches for its Bazel-stamped jars. */
  private static String translateJarExclusions(String args, Map<String, String> processedJarNames) {
    return EXCLUDE_CONFIG_JAR
        .matcher(args)
        .replaceAll(
            match -> {
              String original = match.group(2).translateEscapes();
              Pattern selector = Pattern.compile(original);
              String aliases =
                  processedJarNames.entrySet().stream()
                      .filter(
                          entry ->
                              selector.matcher(entry.getValue()).find()
                                  && !selector.matcher(entry.getKey()).find())
                      .map(entry -> Pattern.quote(entry.getKey()))
                      .collect(Collectors.joining("|"));
              if (aliases.isEmpty()) {
                return Matcher.quoteReplacement(match.group());
              }
              String expanded = "(?:" + original + ")|(?:^|[/\\\\])(?:" + aliases + ")$";
              return Matcher.quoteReplacement(match.group(1) + quoteForArgumentFile(expanded));
            });
  }
}
