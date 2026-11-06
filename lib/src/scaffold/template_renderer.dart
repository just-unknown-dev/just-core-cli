/// Filling in a template's files for a new project.
library;

import '../manifests/package_set.dart';
import '../manifests/pubspec_editor.dart';
import 'project_names.dart';

/// Fills a template's placeholders for one project.
///
/// A placeholder is a key in double braces. The names every project has
/// come from [ProjectNames]: `{{name}}` (the package name), `{{App}}` (the
/// app widget's class), and the title — `{{title}}` as it is (for comments
/// and Markdown), or escaped for where it goes: `{{title.dart}}` in a Dart
/// string quoted with `'`, `{{title.yaml}}` in a YAML string quoted with
/// `"`, `{{title.json}}`, `{{title.xml}}` and `{{title.c}}` (a C/C++
/// string). A product adds its own values, and lists of lines (a pubspec's
/// dependencies), each written as lines of their own.
///
/// Each placeholder is filled once: what is filled in is never read as a
/// placeholder. One nobody gave a value for is left as it is.
abstract final class TemplateRenderer {
  static final RegExp _placeholder = RegExp(
    r'\{\{([A-Za-z_]+(?:\.[a-z]+)?)\}\}(\r?\n)?',
  );

  /// The values every project has, by placeholder: its names and its
  /// title, escaped for each kind of file.
  static Map<String, String> namesOf(ProjectNames names) => {
    'name': names.name,
    'title': names.title,
    'title.dart': ProjectNames.dartString(names.title),
    'title.yaml': ProjectNames.yamlString(names.title),
    'title.json': ProjectNames.jsonString(names.title),
    'title.xml': ProjectNames.xmlText(names.title),
    'title.c': ProjectNames.cString(names.title),
    'App': names.app,
  };

  /// [files] (path → text) with their placeholders filled for [names],
  /// plus [values] and [lines]. A placeholder in [lines] is replaced, with
  /// the line break after it, by its lines, each ending in a line break
  /// (nothing at all for none). Throws [ArgumentError] for a title with a
  /// [ProjectNames.titleProblem].
  static Map<String, String> render(
    Map<String, String> files, {
    required ProjectNames names,
    Map<String, String> values = const {},
    Map<String, List<String>> lines = const {},
  }) {
    final titleProblem = ProjectNames.titleProblem(names.title);
    if (titleProblem != null) {
      throw ArgumentError.value(names.title, 'names.title', titleProblem);
    }
    final all = {...namesOf(names), ...values};
    String fill(String text) {
      // A block's lines end as the file's lines do.
      final fileEnding = text.contains('\r\n') ? '\r\n' : '\n';
      return text.replaceAllMapped(_placeholder, (m) {
        final key = m.group(1)!;
        final newline = m.group(2) ?? '';
        final block = lines[key];
        if (block != null) {
          final nl = newline.isEmpty ? fileEnding : newline;
          return block.isEmpty ? '' : '${block.join(nl)}$nl';
        }
        final value = all[key];
        return value == null ? m.group(0)! : '$value$newline';
      });
    }

    return {for (final e in files.entries) e.key: fill(e.value)};
  }

  /// The pubspec lines for [package]: a constraint, a git source, or a
  /// constraint resolved through a path override ([hosted], for linked
  /// checkouts). Each value is written as [PubspecEditor.scalar] writes it
  /// — quoted when YAML would read it otherwise (`>=1.0.0 <2.0.0`, a URL
  /// with a `#`) — so it reads back as the same string.
  static List<String> dependencyLines(
    SetPackage package, {
    bool hosted = false,
  }) {
    final q = PubspecEditor.scalar;
    if (package.source == PackageSource.git && !hosted) {
      return [
        '  ${package.name}:',
        '    git:',
        '      url: ${q(package.git ?? '')}',
        '      ref: ${q(package.ref ?? '')}',
        if (package.path != null) '      path: ${q(package.path!)}',
      ];
    }
    return ['  ${package.name}: ${q(package.constraint)}'];
  }
}
