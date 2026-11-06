/// The project toolkit `just` and its plugins share: finding a project,
/// editing its pubspecs without disturbing them, changing it all or nothing,
/// running pub, and reading what pub resolved.
///
/// - [JustProject]: a project folder, and [writeTextAtomic] for its files;
///   [JustProjectFile]: its `just.json`, read and saved with
///   [JustProject.readProjectFile] and [JustProject.writeProjectFile];
///   [ProjectPaths]: the names of its files and folders.
/// - [PubspecEditor]: edits inside one tool's [ManagedBlock], keeping every
///   other line, comment and line ending as it was.
/// - [OverridesTarget]: which file pub reads `dependency_overrides` from.
/// - [ProjectLock] and [ProjectTransaction]: one change at a time, journalled
///   so a failure or a crash is undone — in [JustProject.changesDir], which
///   `flutter clean` leaves alone.
/// - [SdkLocator], [PubRunner]: the Flutter SDK, and `pub get`;
///   [ResolutionFiles]: what `pub get` writes, for a change to back up.
/// - [PackageConfig], [PackageGraph]: what pub resolved.
/// - [PackageSet] and [SetPackage]: package versions that work together;
///   [ToolSet]: the tools `just` keeps a project on, and the kinds of
///   project `just create` makes; [DevLinks]: overrides to local checkouts.
/// - [ProjectNames], [TemplateRenderer] and [GitIgnores]: a new project's
///   names, its template filled in, and its `.gitignore`.
/// - [Version], [VersionConstraint], [JsonFields], [PackageNames],
///   [PubspecFields], [Sha256], [UserPaths], and paths: [normalPath],
///   [resolveDots], [resolvePath], [samePath].
library;

export 'src/foundation/foundation.dart';
export 'src/manifests/manifests.dart';
export 'src/project/project.dart';
export 'src/scaffold/scaffold.dart';
