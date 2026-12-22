import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Content-addressed PNG crops attached to scanned-document excerpts.
/// Only the portable relative path is stored in `tb_notes.excerpt_snapshot`.
class NoteExcerptSnapshotStore {
  static const rootFolder = 'note-excerpts-v1';
  static const maxBytes = 3 * 1024 * 1024;
  static final _bookId = RegExp(r'^[a-f0-9]{32}$');
  static final _name = RegExp(r'^[a-f0-9]{64}\.png$');

  static Future<Directory> root() async => Directory(
      '${(await getApplicationSupportDirectory()).path}/$rootFolder');

  static Future<Directory> bookDirectory(String bookMd5) async =>
      Directory('${(await root()).path}/${bookMd5.toLowerCase()}');

  /// Returns the relative path stored in `BookNote.excerptSnapshot`, or null
  /// when the book has no portable content id or the image is too large.
  static Future<String?> savePng({
    required String bookMd5,
    required Uint8List bytes,
  }) async {
    final id = bookMd5.toLowerCase();
    if (!_bookId.hasMatch(id) ||
        bytes.isEmpty ||
        bytes.length > maxBytes) {
      return null;
    }
    final name = '${sha256.convert(bytes)}.png';
    final directory = await bookDirectory(id);
    await directory.create(recursive: true);
    final file = File('${directory.path}/$name');
    if (!await file.exists() || await file.length() != bytes.length) {
      final temporary = File(
          '${directory.path}/$name.${DateTime.now().microsecondsSinceEpoch}.part');
      try {
        await temporary.writeAsBytes(bytes, flush: true);
        await temporary.rename(file.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
    }
    return '$rootFolder/$id/$name';
  }

  /// Resolve a stored relative path without ever escaping the app support dir.
  static Future<File?> resolve(String? relativePath) async {
    if (relativePath == null || relativePath.isEmpty) return null;
    final parts = relativePath.split('/');
    if (parts.length != 3 ||
        parts[0] != rootFolder ||
        !_bookId.hasMatch(parts[1]) ||
        !_name.hasMatch(parts[2])) {
      return null;
    }
    final file = File(
        '${(await root()).path}/${parts[1]}/${parts[2]}');
    if (!await file.exists()) return null;
    if (await file.length() > maxBytes) return null;
    return file;
  }

  static Future<Map<String, File>> listLocal(String bookMd5) async {
    final id = bookMd5.toLowerCase();
    if (!_bookId.hasMatch(id)) return const {};
    final directory = await bookDirectory(id);
    if (!await directory.exists()) return const {};
    final result = <String, File>{};
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!_name.hasMatch(name)) continue;
      if (await entity.length() > maxBytes) continue;
      result[name] = entity;
    }
    return result;
  }

  static String? nameOfBytes(Uint8List bytes) =>
      bytes.isEmpty || bytes.length > maxBytes
          ? null
          : '${sha256.convert(bytes)}.png';
}
