/// The core of `just`, the Just ecosystem's command-line tool: the toolkit
/// every platform can use, and — where there is a real machine — the
/// command framework plugins build on.
///
/// **On every platform, the web included (JavaScript and WebAssembly):**
/// - [JsonFields], [PackageNames], [Version] and [VersionConstraint];
///   [Sha256].
/// - [ZipArchive] and [ZipWriter] (with [SafePaths]): ZIP files read and
///   written in memory.
/// - [PubspecEditor], [ManagedBlock] and [PubspecConstraints]: pubspec
///   edits that keep every other byte.
/// - [TemplateRenderer], [ProjectNames] and [GitIgnores]: a new project's
///   files.
/// - [PackageSet], [ToolSet] and [SetPackage]: versions that work together.
/// - [JustProjectFile] (`just.json`), [ProjectPaths], [PluginManifest]
///   (`just_plugin.json`), [PubspecFields], [Finding], [ExitCodes] and the
///   failures, [CancelToken], [GitHubRepo], [justCoreCliVersion].
/// - Paths as text: [normalPath], [resolveDots], [resolvePath].
///
/// **Where `dart:io` is (Windows, macOS, Linux, Android, iOS)**, the
/// library also exports the command framework and the tool: `runJust` and
/// `runJustPlugin`, `JustCommand`, `JustRunner`, `JustContext`, `Output`,
/// `Launcher`, the plugins and their trust rule (`PluginTrust`, which also
/// decides whether a project's pinned `just` gets a run),
/// `runTrustedPlugin`. A
/// plugin is a package with a `just_plugin.json` that names its commands
/// and hooks, and a `bin/just_plugin.dart` that runs them with
/// `runJustPlugin`.
///
/// The project toolkit on disk — `JustProject`, transactions, pub — is in
/// `package:just_core_cli/project.dart`; downloads in
/// `package:just_core_cli/fetch.dart`. Both need `dart:io`.
library;

export 'src/archive/archive.dart';
export 'src/foundation/foundation.dart';
export 'src/manifests/manifests.dart';
export 'src/reporting/reporting.dart';
export 'src/scaffold/scaffold.dart';
// The command framework and the tool where there is a machine; nothing
// more on the web. The dart:io barrels are the default, so the analyzer
// and dartdoc see them.
export 'src/cli/cli.dart' if (dart.library.js_interop) 'src/web.dart';
export 'src/commands/commands.dart' if (dart.library.js_interop) 'src/web.dart';
