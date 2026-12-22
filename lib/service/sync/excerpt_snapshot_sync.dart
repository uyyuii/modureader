import 'dart:async';
import 'dart:io';

import 'package:anx_reader/models/book.dart';
import 'package:anx_reader/models/remote_file.dart';
import 'package:anx_reader/service/notes/excerpt_snapshot_store.dart';
import 'package:anx_reader/service/sync/sync_client_base.dart';
import 'package:crypto/crypto.dart';

/// Content-addressed excerpt snapshots travel beside the OCR reflow cache.
/// Immutable filenames make concurrent devices upload/download-only: no merge
/// metadata and no conflict can overwrite another device's rendered crop.
class ExcerptSnapshotSync {
  ExcerptSnapshotSync({required this.client, required this.cache});
  static const root = 'modu/note-excerpts-v1';
  final SyncClientBase client;
  final Directory cache;
  static Future<void> _pending = Future<void>.value();
  static final _bookId = RegExp(r'^[a-f0-9]{32}$');
  static final _name = RegExp(r'^[a-f0-9]{64}\.png$');

  Future<void> sync(Iterable<Book> books) async {
    final previous = _pending;
    final done = Completer<void>();
    _pending = done.future;
    await previous;
    try {
      await _sync(books);
    } finally {
      done.complete();
    }
  }

  Future<void> _sync(Iterable<Book> books) async {
    final candidates = <Book>[];
    for (final book in books) {
      if (!book.isDeleted &&
          _bookId.hasMatch((book.md5 ?? '').toLowerCase())) {
        candidates.add(book);
      }
    }
    if (candidates.isEmpty) return;
    await cache.create(recursive: true);
    final staging = await cache.createTemp('excerpt-sync-');
    try {
      final remoteRoot = await client.readProps(root);
      if (remoteRoot != null && remoteRoot.isDir != true) {
        throw const FormatException('Invalid excerpt sync directory');
      }
      for (final book in candidates) {
        final id = book.md5!.toLowerCase();
        final local = await NoteExcerptSnapshotStore.listLocal(id);
        final folder = '$root/$id';
        final remote = <String, RemoteFile>{};
        if (remoteRoot != null) {
          final folderProps = await client.readProps(folder);
          if (folderProps != null) {
            if (folderProps.isDir != true) {
              throw const FormatException('Invalid excerpt sync folder');
            }
            for (final entry
                in await client.readSyncDirectory(folder)) {
              final name = entry.name ?? '';
              if (const {'.DS_Store', 'Thumbs.db', 'desktop.ini'}
                  .contains(name)) {
                continue;
              }
              if (entry.isDir != false ||
                  !_name.hasMatch(name) ||
                  (entry.size ?? 0) > NoteExcerptSnapshotStore.maxBytes ||
                  remote.length >= 5000) {
                continue;
              }
              remote[name] = entry;
            }
          }
        }
        if (local.isEmpty && remote.isEmpty) continue;
        final directory = await NoteExcerptSnapshotStore.bookDirectory(id);
        for (final entry in remote.entries) {
          if (local.containsKey(entry.key)) continue;
          await directory.create(recursive: true);
          final temp = File('${staging.path}/${entry.key}.part');
          if (await temp.exists()) await temp.delete();
          await client.downloadFile('$folder/${entry.key}', temp.path,
              onProgress: (received, _) {
            if (received > NoteExcerptSnapshotStore.maxBytes) {
              throw const FormatException('Excerpt snapshot too large');
            }
          });
          if (await temp.length() > NoteExcerptSnapshotStore.maxBytes) {
            await temp.delete();
            continue;
          }
          final digest = await sha256.bind(temp.openRead()).first;
          if (digest.toString() != entry.key.split('.').first) {
            await temp.delete();
            continue;
          }
          await temp.rename('${directory.path}/${entry.key}');
        }
        final missing =
            local.keys.where((name) => !remote.containsKey(name)).toList();
        if (missing.isNotEmpty) {
          await client.mkdirAll(folder);
          for (final name in missing) {
            await client.uploadFile(local[name]!.path, '$folder/$name');
          }
        }
      }
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }
}
