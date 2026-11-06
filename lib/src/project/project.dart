/// A project on disk: finding it, writing its files, linking checkouts,
/// running pub and reading what it resolved, and changing it all or
/// nothing. Needs `dart:io`.
library;

export 'changes/project_lock.dart';
export 'changes/project_transaction.dart';
export 'dev_links.dart';
export 'file_writes.dart';
export 'just_project.dart';
export 'pub/flutter_sdk.dart';
export 'pub/overrides_target.dart';
export 'pub/package_config.dart';
export 'pub/package_graph.dart';
export 'pub/pub_runner.dart';
export 'pub/resolution_files.dart';
export 'sdk_settings.dart';
export 'user_paths.dart';
