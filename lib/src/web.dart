/// What `package:just_core_cli/just_core_cli.dart` adds on the web: nothing.
///
/// The command framework and the tool (`cli/` and `commands/`) run
/// programs and read files, so on the web — JavaScript or WebAssembly — the
/// library holds only its cross-platform toolkit: JSON fields, names and
/// versions, SHA-256, paths as text, ZIP reading and writing, pubspec
/// edits, templates, package sets, `just.json` and plugin manifests.
library;
