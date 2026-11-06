/// The folder changes in progress keep what undoes them in, and where
/// just_core_cli 0.1 kept it.
library;

import 'dart:io';

import 'package:meta/meta.dart';

import '../file_writes.dart';
import '../just_project.dart';

/// Where just_core_cli 0.1 kept its journals: `flutter clean` deletes it.
/// `ProjectTransaction.recover` moves what it finds there to
/// [JustProject.changesDir], or recovers it where it is.
@internal
const String legacyJournals = '${JustProject.workDir}/txn';

/// Where just_core_cli 0.1 staged folders before moving them in.
@internal
const String legacyStaging = '${JustProject.workDir}/staging';

/// Where just_core_cli 0.1 took the project lock: a change still holding
/// it there keeps a newer `just` out too.
@internal
const String legacyLock = '${JustProject.workDir}/lock';

/// What [JustProject.changesDir]'s own `.gitignore` says: nothing in it is
/// ever committed, whatever the project's `.gitignore` says.
@internal
const String changesGitIgnore =
    '# Changes in progress (just_core_cli): journals, backups, the lock.\n'
    '# Never committed.\n'
    '*\n';

/// Makes [project]'s [JustProject.changesDir], with its `.gitignore`, and
/// returns it.
@internal
Directory changesFolder(JustProject project) {
  final dir = project.dir(JustProject.changesDir)..createSync(recursive: true);
  final ignore = File('${dir.path}/.gitignore');
  if (!ignore.existsSync()) {
    try {
      writeTextAtomic(ignore, changesGitIgnore);
    } on FileSystemException {
      // The change goes on: git would only show the folder.
    }
  }
  return dir;
}
