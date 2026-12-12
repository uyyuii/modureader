import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'android_storage_migration.dart';

/// Android's app-specific external files directory, not a public user folder.
Future<Directory> androidDataDirectory() async {
  final directory = await getExternalStorageDirectory();
  if (directory == null) {
    throw const FileSystemException('Android/data 存储暂不可用，请检查存储后重试');
  }
  return directory;
}

Future<void> prepareAndroidStorage() async {
  final documents = (await getApplicationDocumentsDirectory()).path;
  final databases = await getDatabasesPath();
  final destination = (await androidDataDirectory()).path;
  // Fast path: a committed receipt plus the migrated database means there is
  // nothing to do. Two stats here replace an isolate spawn on every cold start.
  final receipt = File(p.join(destination, '.modu-storage-v1.json'));
  final migratedDb =
      File(p.join(destination, 'databases', 'app_database.db'));
  if (await receipt.exists() && await migratedDb.exists()) return;
  // Large fonts/models/indexes are copied and hashed away from the UI isolate.
  await Isolate.run(() => AndroidStorageMigration(
        documents: Directory(documents),
        databases: Directory(databases),
        destination: Directory(destination),
      ).run());
}
