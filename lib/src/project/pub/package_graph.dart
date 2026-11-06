/// Who depends on whom: `.dart_tool/package_graph.json`.
library;

import '../../foundation/version.dart';
import 'pub_files.dart';

/// One package in [PackageGraph].
final class GraphNode {
  /// [name] at [version], depending on [dependencies] and, for root
  /// packages, [devDependencies].
  const GraphNode(
    this.name,
    this.version,
    this.dependencies,
    this.devDependencies,
  );

  /// The package's name.
  final String name;

  /// Its resolved version, when it has a valid one.
  final Version? version;

  /// What it depends on.
  final List<String> dependencies;

  /// What it depends on for development (root packages only).
  final List<String> devDependencies;
}

/// `.dart_tool/package_graph.json`: who depends on whom, and at which
/// version — what a tool checks constraints against, since overrides
/// skip pub's own checks.
final class PackageGraph {
  /// A graph of [nodes], [roots] being the project's own packages.
  const PackageGraph(this.roots, this.nodes);

  /// The project's graph, or null when pub has not written one. For a
  /// member of a pub workspace it is the workspace's.
  static PackageGraph? read(String projectRoot) {
    final file = resolvedPubFile(projectRoot, 'package_graph.json');
    if (file == null) return null;
    final json = readJsonFile(file);
    if (json is! Map) return null;
    final nodes = <String, GraphNode>{};
    for (final p in jsonList(json['packages'])) {
      if (p is! Map || p['name'] is! String) continue;
      final name = p['name'] as String;
      nodes[name] = GraphNode(
        name,
        Version.tryParse('${p['version'] ?? ''}'),
        [for (final d in jsonList(p['dependencies'])) '$d'],
        [for (final d in jsonList(p['devDependencies'])) '$d'],
      );
    }
    return PackageGraph([for (final r in jsonList(json['roots'])) '$r'], nodes);
  }

  /// The project's own package (and workspace members).
  final List<String> roots;

  /// Every package, by name.
  final Map<String, GraphNode> nodes;

  /// [name]'s resolved version, or null.
  Version? versionOf(String name) => nodes[name]?.version;

  /// The packages that depend on [name] directly (dev dependencies of the
  /// roots included).
  Set<String> dependentsOf(String name) => {
    for (final n in nodes.values)
      if (n.dependencies.contains(name) || n.devDependencies.contains(name))
        n.name,
  };

  /// Whether a release build can reach [name]: it is a dependency (not
  /// only a dev dependency) of a root, directly or through others.
  bool shipsWithApp(String name) {
    final seen = <String>{};
    final queue = [for (final r in roots) ...?nodes[r]?.dependencies];
    while (queue.isNotEmpty) {
      final next = queue.removeLast();
      if (!seen.add(next)) continue;
      if (next == name) return true;
      queue.addAll(nodes[next]?.dependencies ?? const []);
    }
    return false;
  }
}
