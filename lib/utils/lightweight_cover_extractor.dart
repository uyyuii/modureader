import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:anx_reader/utils/import_book.dart' show saveImageBytesToLocal;
import 'package:anx_reader/utils/log/common.dart';
import 'package:archive/archive_io.dart' hide ZLibDecoder;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

typedef _CoverBytes = ({Uint8List bytes, String extension});

class _CoverJobRequest {
  const _CoverJobRequest(this.id, this.path);
  final int id;
  final String path;
}

typedef _CoverJobReply = ({int id, _CoverBytes? bytes});

/// A long-lived worker: zip parsing and image decoding are CPU/memory heavy.
/// The previous `compute()` call spawned and tore down one isolate per book,
/// so a 1000-book directory import paid 1000 isolate startups. Two reusable
/// isolates keep the work off the UI thread with bounded concurrency.
void _coverWorkerEntry(SendPort mainPort) async {
  final receivePort = ReceivePort();
  mainPort.send(receivePort.sendPort);
  await for (final message in receivePort) {
    if (message is! _CoverJobRequest) continue;
    _CoverBytes? result;
    try {
      result = await LightweightCoverExtractor.epubCoverForIsolate(message.path);
    } catch (_) {
      result = null;
    }
    mainPort.send((id: message.id, bytes: result));
  }
}

class _CoverWorker {
  const _CoverWorker(this.index, this.isolate, this.port, this.responsePort);

  final int index;
  final Isolate isolate;
  final SendPort port;
  final ReceivePort responsePort;
  int pending = 0;
}

/// Extracts a cover directly from the book file on disk, without a WebView.
///
/// The old cover-only path went through `getBookMetadata(coverOnly: true)`,
/// which creates a headless WebView whose bootstrap unconditionally fetches
/// the *whole book* into a browser Blob (see `book.js` `loadBook`). Chromium
/// spills large Blobs to `app_webview/default/blob_storage/<uuid>`, so a
/// directory scan of a few hundred books produced hundreds of megabytes of
/// random-name files. This extractor never opens a WebView:
///  * EPUB: read only the zip central directory plus the one cover entry.
///  * PDF:  render page 1 with Android's system PdfRenderer via a method
///          channel; the app never loads the PDF into a WebView for this.
///
/// Writing still goes through [saveImageBytesToLocal], so the configurable
/// cover size/quality, the `cover/<id>-<ts>` naming and the sync/WebDAV paths
/// are identical to a normal import.
class LightweightCoverExtractor {
  LightweightCoverExtractor._();

  static const MethodChannel _channel =
      MethodChannel('com.modu.reader/book_folder');

  /// A cover is one small picture, never a whole book. Refuse oversized
  /// entries so a malformed epub cannot balloon memory. 24MiB is kept because
  /// some z-library EPUBs ship a high-quality 1000x1400 JPEG at ~24MB; the
  /// real OOM protection is the pixel/edge limit below.
  static const int _maxImageBytes = 24 * 1024 * 1024;

  /// Decoding a 10000x10000 JPEG allocates ~400MB of RGBA. A cover never
  /// needs that; reject by dimensions *before* calling img.decodeImage.
  /// The pixel budget stays at 16M (the real OOM guard). The edge alone was
  /// raised from 4096 to 5000: tall scans such as 3157x4465 (14.1M px) are
  /// legitimate front covers, and the 16M budget still rejects anything
  /// that would allocate an unreasonable bitmap. Decoding happens on a
  /// worker isolate and saveImageBytesToLocal re-encodes at <=600x900,
  /// so admitting these covers costs no UI-frame memory.
  static const int _maxImagePixels = 16 * 1024 * 1024;
  static const int _maxImageEdge = 5000;

  /// The startup legacy repair and the cover widget's lazy request can target
  /// the same row at the same time. Share the work so only one file is written.
  static final Map<int, Future<String?>> _inFlight =
      <int, Future<String?>>{};

  // Reusable worker isolates and their in-flight jobs. Two workers are enough
  // to overlap I/O and inflate without exhausting memory on a phone.
  static const int _workerCount = 2;
  static final List<_CoverWorker?> _workers =
      List<_CoverWorker?>.filled(_workerCount, null);
  static final Map<int, Completer<_CoverBytes?>> _jobs =
      <int, Completer<_CoverBytes?>>{};
  static final Map<int, _CoverWorker> _jobWorkers = <int, _CoverWorker>{};
  static int _nextJobId = 0;

  static Future<_CoverWorker> _workerAt(int index) async {
    final existing = _workers[index];
    if (existing != null) return existing;
    final ready = Completer<SendPort>();
    final responsePort = ReceivePort();
    responsePort.listen((message) {
      if (message is SendPort) {
        if (!ready.isCompleted) ready.complete(message);
        return;
      }
      if (message is! _CoverJobReply) return;
      final worker = _jobWorkers.remove(message.id);
      if (worker != null && worker.pending > 0) worker.pending--;
      final completer = _jobs.remove(message.id);
      if (completer != null && !completer.isCompleted) {
        completer.complete(message.bytes);
      }
    });
    final isolate = await Isolate.spawn(
      _coverWorkerEntry,
      responsePort.sendPort,
      onError: responsePort.sendPort,
      onExit: responsePort.sendPort,
    );
    final sendPort = await ready.future.timeout(const Duration(seconds: 15));
    final worker = _CoverWorker(index, isolate, sendPort, responsePort);
    _workers[index] = worker;
    return worker;
  }

  static Future<_CoverBytes?> _extractOnWorker(String path) async {
    final first = await _workerAt(0);
    final second = await _workerAt(1);
    final worker = first.pending <= second.pending ? first : second;
    final id = ++_nextJobId;
    final completer = Completer<_CoverBytes?>();
    _jobs[id] = completer;
    _jobWorkers[id] = worker;
    worker.pending++;
    worker.port.send(_CoverJobRequest(id, path));
    try {
      return await completer.future.timeout(const Duration(seconds: 45));
    } on TimeoutException catch (_) {
      // A malformed book must never block the queue forever. Drop this job
      // and restart the worker so the next book still gets a clean isolate.
      _jobs.remove(id);
      _jobWorkers.remove(id);
      if (worker.pending > 0) worker.pending--;
      worker.isolate.kill(priority: Isolate.immediate);
      worker.responsePort.close();
      _workers[worker.index] = null;
      return null;
    }
  }

  /// Returns the database-relative cover path, or null when the format is
  /// unsupported or the book has no usable embedded cover.
  static Future<String?> extract({
    required String fileFullPath,
    required int bookId,
  }) {
    final pending = _inFlight[bookId];
    if (pending != null) return pending;
    final future = _extract(fileFullPath: fileFullPath, bookId: bookId);
    _inFlight[bookId] = future;
    return future.whenComplete(() => _inFlight.remove(bookId));
  }

  /// Decode a cover from a book file into raw image bytes. Shared by the
  /// database cover writer and the WebDAV cover cache (which reuses an
  /// already-downloaded cache file without a database row/book id).
  static Future<_CoverBytes?> coverBytes(String fileFullPath) async {
    if (!await File(fileFullPath).exists()) return null;
    final format = p.extension(fileFullPath).replaceFirst('.', '').toLowerCase();
    Uint8List? bytes;
    var imageExtension = 'jpg';
    try {
      switch (format) {
        case 'epub':
          // Zip central-directory parsing + candidate image decoding are
          // synchronous CPU work. The reusable worker isolates keep them off
          // the UI thread without paying one spawn per book.
          final found = await _extractOnWorker(fileFullPath);
          if (found == null) return null;
          bytes = found.bytes;
          imageExtension = found.extension;
          break;
        case 'pdf':
          bytes = await _pdfCover(fileFullPath);
          break;
        default:
          return null;
      }
    } catch (error) {
      AnxLog.warning('Lightweight cover extraction failed: $error');
      return null;
    }
    if (bytes == null || bytes.isEmpty || _tooManyPixels(bytes)) return null;
    // EPUB candidates are already decoded and validated inside the worker;
    // decoding them again on the UI isolate was pure frame-time waste.
    return (bytes: bytes, extension: imageExtension);
  }

  static const String _corruptEpubMessage =
      'EPUB 文件损坏或未下载完整（缺少 ZIP 目录），请重新下载或复制完整文件 / '
      'EPUB is incomplete or corrupt (missing ZIP directory)';

  /// Fail fast on truncated EPUBs. An interrupted download can still start
  /// with `PK`, so the zip/WebView parsers tried to scan a book with no End
  /// Of Central Directory record and the import dialog spun forever. Read
  /// only the file tail (at most ~65 KiB), which is cheap even for big books.
  static Future<void> validateEpubZip(String path) async {
    if (p.extension(path).toLowerCase() != '.epub') return;
    final file = File(path);
    if (!await file.exists()) {
      throw const FormatException('EPUB 文件不存在 / EPUB file not found');
    }
    final length = await file.length();
    if (length < 22) throw const FormatException(_corruptEpubMessage);

    final scanLength = length < 66560 ? length : 66560;
    final tailStart = length - scanLength;
    final raf = await file.open();
    try {
      await raf.setPosition(tailStart);
      final tail = await raf.read(scanLength);
      var relative = -1;
      for (var i = tail.length - 22; i >= 0; i--) {
        if (tail[i] != 0x50 ||
            tail[i + 1] != 0x4b ||
            tail[i + 2] != 0x05 ||
            tail[i + 3] != 0x06) {
          continue;
        }
        final commentLength = tail[i + 20] | (tail[i + 21] << 8);
        if (tailStart + i + 22 + commentLength <= length) {
          relative = i;
          break;
        }
      }
      if (relative < 0) throw const FormatException(_corruptEpubMessage);

      int u32(int offset) => tail[offset] |
          (tail[offset + 1] << 8) |
          (tail[offset + 2] << 16) |
          (tail[offset + 3] << 24);
      final directorySize = u32(relative + 12);
      final directoryOffset = u32(relative + 16);
      if (directorySize <= 0 ||
          directoryOffset <= 0 ||
          directoryOffset >= length ||
          directoryOffset + directorySize > length) {
        throw const FormatException(_corruptEpubMessage);
      }
      await raf.setPosition(directoryOffset);
      final signature = await raf.read(4);
      if (signature.length < 4 ||
          signature[0] != 0x50 ||
          signature[1] != 0x4b ||
          signature[2] != 0x01 ||
          signature[3] != 0x02) {
        throw const FormatException(_corruptEpubMessage);
      }
    } finally {
      await raf.close();
    }
  }

  static Future<String?> _extract({
    required String fileFullPath,
    required int bookId,
  }) async {
    if (bookId <= 0) return null;
    final found = await coverBytes(fileFullPath);
    if (found == null) return null;
    final name = 'cover/$bookId-${DateTime.now().microsecondsSinceEpoch}';
    return saveImageBytesToLocal(found.bytes, name,
        extension: found.extension);
  }

  /// Read the publication title/creator from an EPUB OPF without a WebView.
  ///
  /// The file browser registers books in bulk; starting `getBookMetadata`
  /// for each one would fetch the whole book into a Chromium Blob and
  /// recreate the `blob_storage` blow-up. Only the zip central directory
  /// and the two small XML entries are inflated here.
  static Future<({String? title, String? author})?> readEpubMetadata(
    String path,
  ) async {
    if (p.extension(path).toLowerCase() != '.epub') return null;
    final input = InputFileStream(path);
    try {
      await validateEpubZip(path);
      final zip = ZipDirectory.read(input);
      final headers = <String, ZipFileHeader>{};
      for (final header in zip.fileHeaders) {
        final name = _normalize(header.filename);
        if (name.isNotEmpty && !name.endsWith('/')) headers[name] = header;
      }
      if (headers.isEmpty) return null;

      var opfPath = 'OEBPS/content.opf';
      final container = await _text(headers, 'META-INF/container.xml');
      if (container != null) {
        try {
          final doc = XmlDocument.parse(container);
          for (final node in doc.descendants.whereType<XmlElement>()) {
            if (node.name.local != 'rootfile') continue;
            final fullPath = node.getAttribute('full-path');
            if (fullPath != null && fullPath.isNotEmpty) {
              opfPath = _normalize(fullPath);
            }
            break;
          }
        } catch (_) {
          // Fall back to the conventional path / scanning for *.opf.
        }
      }
      final opf =
          await _text(headers, opfPath) ?? await _firstOpfText(headers);
      if (opf == null) return null;

      try {
        final doc = XmlDocument.parse(opf);
        for (final metadata in doc.descendants.whereType<XmlElement>()) {
          if (metadata.name.local != 'metadata') continue;
          String? title;
          final authors = <String>[];
          for (final node in metadata.children.whereType<XmlElement>()) {
            final local = node.name.local.toLowerCase();
            final prefix = (node.name.prefix ?? '').toLowerCase();
            if (local != 'title' && local != 'creator') continue;
            // Dublin Core is the normal case; accept unprefixed elements in
            // the few OPFs that declare a default DC namespace.
            if (prefix.isNotEmpty && prefix != 'dc') continue;
            final value = node.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
            if (value.isEmpty) continue;
            if (local == 'title') {
              title ??= _usableTitle(value);
            } else if (authors.length < 8 && !authors.contains(value)) {
              authors.add(value);
            }
          }
          return (
            title: title,
            author: authors.isEmpty ? null : authors.join(', '),
          );
        }
      } catch (_) {
        // A malformed OPF is not fatal: callers keep the file-name fallback.
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      await input.close();
    }
  }

  static String? _usableTitle(String value) =>
      value.toLowerCase() == 'unknown' ? null : value;

  // ---------------------------------------------------------------------------
  // PDF: first page via Android's system renderer (API 21+). No Dart PDF
  // package exists in this project and the WebView route is what we are
  // removing, so a tiny platform channel is the only complete option.
  // ---------------------------------------------------------------------------
  static Future<Uint8List?> _pdfCover(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('renderPdfCover', {
        'path': path,
        'maxWidth': 600,
      });
    } catch (error) {
      AnxLog.warning('PDF first-page cover unavailable: $error');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // EPUB: only the zip central directory and the chosen cover entry are read.
  // ---------------------------------------------------------------------------

  /// Public bridge used by the long-lived cover workers.
  static Future<_CoverBytes?> epubCoverForIsolate(String path) =>
      _epubCover(path);

  static Future<_CoverBytes?> _epubCover(String path) async {
    final input = InputFileStream(path);
    try {
      await validateEpubZip(path);
      final zip = ZipDirectory.read(input);
      final headers = <String, ZipFileHeader>{};
      for (final header in zip.fileHeaders) {
        final name = _normalize(header.filename);
        if (name.isNotEmpty && !name.endsWith('/')) headers[name] = header;
      }
      if (headers.isEmpty) return null;

      var opfPath = 'OEBPS/content.opf';
      final container = await _text(headers, 'META-INF/container.xml');
      if (container != null) {
        try {
          final doc = XmlDocument.parse(container);
          for (final node in doc.descendants.whereType<XmlElement>()) {
            if (node.name.local != 'rootfile') continue;
            final fullPath = node.getAttribute('full-path');
            if (fullPath != null && fullPath.isNotEmpty) {
              opfPath = _normalize(fullPath);
            }
            break;
          }
        } catch (_) {
          // Fall back to the conventional path / scanning for *.opf.
        }
      }
      final opf =
          await _text(headers, opfPath) ?? await _firstOpfText(headers);
      if (opf == null) return null;

      // foliate-js uses a short-circuit `??` chain: the first tier that
      // resolves wins, and an XHTML cover page's <img> is resolved *in place*.
      // A flat "try every image" list let a body illustration or a page with
      // a "注" marker beat the real cover, so candidates are grouped by tier.
      for (final tier in _coverCandidateTiers(opf, opfPath)) {
        for (final candidate in tier) {
          final found = await _tryCoverCandidate(headers, candidate);
          if (found != null) return found;
        }
      }
      // No cover was declared in any standard tier. Rather than give up (which
      // made "refresh cover" fail on perfectly ordinary books), fall back to a
      // heuristic that picks the most cover-like image. It runs only after all
      // standard tiers fail, so it can never override a correct cover.
      return _smartFallbackCover(headers, opf, opfPath);
    } finally {
      await input.close();
    }
  }

  /// Cover candidates grouped by priority, mirroring foliate-js `epub.js`'s
  /// short-circuit `??` chain. Each tier is tried completely before the next;
  /// the old flat list let tier-7 "any image" candidates win over an XHTML
  /// cover page whose <img> was appended to the end of the same list.
  static List<List<String>> _coverCandidateTiers(String opf, String opfPath) {
    final tiers = <List<String>>[];
    void addTier(List<String?> hrefs) {
      final tier = <String>[];
      for (final href in hrefs) {
        if (href == null || href.isEmpty) continue;
        final resolved = _resolveHref(href, opfPath);
        if (!tier.contains(resolved)) tier.add(resolved);
      }
      if (tier.isNotEmpty) tiers.add(tier);
    }

    try {
      final doc = XmlDocument.parse(opf);
      final items = doc.descendants
          .whereType<XmlElement>()
          .where((node) => node.name.local == 'item')
          .toList();
      bool isImage(XmlElement node) =>
          (node.getAttribute('media-type') ?? '')
              .toLowerCase()
              .startsWith('image/');
      String? hrefOfId(String? id) {
        if (id == null || id.isEmpty) return null;
        for (final item in items) {
          if (item.getAttribute('id') == id) return item.getAttribute('href');
        }
        return null;
      }

      // Tier 1: EPUB 3 `properties="cover-image"`. Do NOT require image
      // media-type here: foliate-js accepts an XHTML cover page and resolves
      // its <img> in getCover(). Requiring image/ was a cause of missed covers.
      addTier(items
          .where((item) => (item.getAttribute('properties') ?? '')
              .toLowerCase()
              .split(RegExp(r'\s+'))
              .contains('cover-image'))
          .map((item) => item.getAttribute('href'))
          .toList());

      // Tier 2: EPUB 2 `<meta name="cover" content="..."/>`.
      addTier(doc.descendants
          .whereType<XmlElement>()
          .where((node) =>
              node.name.local == 'meta' &&
              node.getAttribute('name')?.toLowerCase() == 'cover')
          .map((node) => hrefOfId(node.getAttribute('content')))
          .toList());

      // Tier 3: `<guide><reference type="cover" href="..."/></guide>`. Match
      // a whole whitespace-delimited token, like foliate-js does.
      addTier(doc.descendants
          .whereType<XmlElement>()
          .where((node) =>
              node.name.local == 'reference' &&
              (node.getAttribute('type') ?? '')
                  .toLowerCase()
                  .split(RegExp(r'\s+'))
                  .contains('cover'))
          .map((node) => node.getAttribute('href'))
          .toList());

      // Tier 4: conventional manifest ids.
      addTier(items
          .where((item) => const ['cover', 'cover-image', 'coverimage']
              .contains((item.getAttribute('id') ?? '').toLowerCase()))
          .map((item) => item.getAttribute('href'))
          .toList());

      // Tier 5: conventional cover file names in the href.
      addTier(items
          .where((item) {
            if (!isImage(item)) return false;
            final href = (item.getAttribute('href') ?? '').toLowerCase();
            return href.contains('/cover.') ||
                href.contains('/cover_') ||
                href.endsWith('cover.jpg') ||
                href.endsWith('cover.jpeg') ||
                href.endsWith('cover.jpe') ||
                href.endsWith('cover.jfif') ||
                href.endsWith('cover.png') ||
                href.endsWith('cover.gif');
          })
          .map((item) => item.getAttribute('href'))
          .toList());

      // Tier 6: title page images.
      addTier(items
          .where((item) =>
              (item.getAttribute('id') ?? '')
                  .toLowerCase()
                  .contains('titlepage') &&
              isImage(item))
          .map((item) => item.getAttribute('href'))
          .toList());
    } catch (_) {
      // Keep the fixed-name fallbacks below even for a malformed OPF.
    }

    // Tier 7: covers shipped outside the manifest. Deliberately drop the old
    // "any raster image" tier: for books with no declared cover it produced a
    // random body illustration / the "注" placeholder instead of no cover.
    // Returning null shows the generated title placeholder, which is honest.
    addTier(const [
      'iTunesArtwork',
      'cover.jpg',
      'cover.jpeg',
      'cover.jfif',
      'cover.png',
      'cover.gif'
    ]);
    return tiers;
  }

  /// Last-resort heuristic for EPUBs whose OPF declares no cover at all.
  /// Runs only after every standard tier failed, so it cannot override a
  /// correctly declared cover. Two signals, tried in order:
  ///   1. The first spine document is often an unmarked cover page; resolve
  ///      its <img>/<image> in place (reuses the same depth guard).
  ///   2. Otherwise score the manifest's raster images by cover-like filename,
  ///      pixel area and early position, rejecting tiny images (icons, the
  ///      "注" marker, ornaments) that caused the old wrong-cover bug.
  static Future<_CoverBytes?> _smartFallbackCover(
    Map<String, ZipFileHeader> headers,
    String opf,
    String opfPath,
  ) async {
    try {
      final doc = XmlDocument.parse(opf);
      final items = doc.descendants
          .whereType<XmlElement>()
          .where((node) => node.name.local == 'item')
          .toList();
      String? hrefOfId(String? id) {
        if (id == null || id.isEmpty) return null;
        for (final item in items) {
          if (item.getAttribute('id') == id) return item.getAttribute('href');
        }
        return null;
      }

      bool largeEnough(Uint8List bytes) {
        if (_tooManyPixels(bytes)) return false;
        try {
          final image = img.decodeImage(bytes);
          if (image == null) return false;
          final short = image.width < image.height ? image.width : image.height;
          // "注" placeholders / icons / decorative rules are a few dozen px.
          // A real cover is at least this tall even in old scans.
          return short >= 120;
        } catch (_) {
          return false;
        }
      }

      // 1. First spine item as a cover page.
      for (final spine in doc.descendants.whereType<XmlElement>()) {
        if (spine.name.local != 'spine') continue;
        for (final ref in spine.children.whereType<XmlElement>()) {
          if (ref.name.local != 'itemref') continue;
          final href = hrefOfId(ref.getAttribute('idref'));
          if (href == null || href.isEmpty) break;
          final resolved = _resolveHref(href, opfPath);
          if (_imageExtension(resolved) == null) {
            // XHTML/SVG page: try each referenced image in place.
            for (final src in await _imagesInCoverPage(headers, resolved)) {
              final found = await _tryCoverCandidate(
                  headers, _resolveHref(src, resolved));
              if (found != null && largeEnough(found.bytes)) return found;
            }
          } else {
            final found = await _tryCoverCandidate(headers, resolved);
            if (found != null && largeEnough(found.bytes)) return found;
          }
          break; // only the first spine item counts as a cover page
        }
        break;
      }

      // 2. Score raster images in the manifest. Keep the scan bounded: only
      // a handful of entries are inflated, and only decodable images count.
      final scored = <({_CoverBytes bytes, double score})>[];
      var position = 0;
      for (final item in items) {
        final media = (item.getAttribute('media-type') ?? '').toLowerCase();
        if (!media.startsWith('image/') || media.contains('svg')) continue;
        final href = item.getAttribute('href');
        if (href == null || href.isEmpty) continue;
        final resolved = _resolveHref(href, opfPath);
        final extension = _imageExtension(resolved);
        if (extension == null) continue;
        final key = _matchEntry(headers, resolved);
        if (key == null) continue;
        final bytes = await _entryBytes(headers[key]!);
        if (bytes == null || _tooManyPixels(bytes) || !largeEnough(bytes)) {
          continue;
        }

        final name = p.posix.basename(resolved).toLowerCase();
        var score = 0.0;
        if (name.contains('cover') || name.contains('封面')) score += 100;
        if (name.contains('title') ||
            name.contains('front') ||
            name.contains('face')) score += 40;
        try {
          final image = img.decodeImage(bytes)!;
          // Prefer a large, portrait-ish image; a cover is usually the
          // biggest raster in the manifest.
          score += (image.width * image.height) / 100000.0;
          if (image.height >= image.width) score += 20;
        } catch (_) {
          continue;
        }
        if (position < 10) score += 10 - position;
        scored.add((bytes: (bytes: bytes, extension: extension), score: score));
        position++;
        if (scored.length >= 24) break;
      }
      if (scored.isEmpty) return null;
      scored.sort((a, b) => b.score.compareTo(a.score));
      return scored.first.bytes;
    } catch (_) {
      return null;
    }
  }

  /// Peek at width/height from JPEG/PNG/GIF/WebP headers without decoding.
  /// Returns null when the format is unknown (the decoder will then decide).
  static (int, int)? _imageDimensions(Uint8List b) {
    if (b.length >= 24 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4e &&
        b[3] == 0x47) {
      final w = (b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19];
      final h = (b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23];
      if (w > 0 && h > 0) return (w, h);
    }
    if (b.length >= 4 && b[0] == 0xff && b[1] == 0xd8) {
      var pos = 2;
      while (pos + 9 < b.length) {
        if (b[pos] != 0xff) {
          pos++;
          continue;
        }
        final marker = b[pos + 1];
        if (marker == 0xd8 ||
            marker == 0xd9 ||
            (marker >= 0xd0 && marker <= 0xd7)) {
          pos += 2;
          continue;
        }
        final segLen = (b[pos + 2] << 8) | b[pos + 3];
        if (segLen < 2) break;
        // SOF0..SOF15 except DHT(0xC4), JPG(0xC8), DAC(0xCC).
        if (marker >= 0xc0 &&
            marker <= 0xcf &&
            marker != 0xc4 &&
            marker != 0xc8 &&
            marker != 0xcc) {
          final h = (b[pos + 5] << 8) | b[pos + 6];
          final w = (b[pos + 7] << 8) | b[pos + 8];
          if (w > 0 && h > 0) return (w, h);
        }
        pos += 2 + segLen;
      }
    }
    if (b.length >= 10 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
      final w = b[6] | (b[7] << 8);
      final h = b[8] | (b[9] << 8);
      if (w > 0 && h > 0) return (w, h);
    }
    // WebP lossy: "RIFF....WEBPVP8 " followed by a 3-byte frame header.
    if (b.length >= 30 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50 &&
        b[12] == 0x56 &&
        b[13] == 0x50 &&
        b[14] == 0x38 &&
        b[15] == 0x20) {
      final w = b[26] | (b[27] << 8) & 0x3fff;
      final h = b[28] | (b[29] << 8) & 0x3fff;
      if (w > 0 && h > 0) return (w, h);
    }
    return null;
  }

  /// Refuse to decode images that would allocate hundreds of MB. The 16M-pixel
  /// budget (plus a 5000px edge) drops pathological images that froze large
  /// imports, while admitting legitimate tall scans up to 14M pixels.
  static bool _tooManyPixels(Uint8List bytes) {
    final dims = _imageDimensions(bytes);
    if (dims == null) return false;
    final (w, h) = dims;
    return w > _maxImageEdge || h > _maxImageEdge || w * h > _maxImagePixels;
  }

  /// Try one candidate. Images are decoded directly; XHTML/SVG cover pages
  /// have their <img>/<image> resolved and tried immediately in place (with a
  /// depth guard) instead of being appended behind unrelated images.
  static Future<_CoverBytes?> _tryCoverCandidate(
    Map<String, ZipFileHeader> headers,
    String candidate, [
    int depth = 0,
  ]) async {
    if (depth > 2) return null;
    final extension = _imageExtension(candidate);
    if (extension == null) {
      for (final src in await _imagesInCoverPage(headers, candidate)) {
        final resolved = _resolveHref(src, candidate);
        final found = await _tryCoverCandidate(headers, resolved, depth + 1);
        if (found != null) return found;
      }
      return null;
    }
    final key = _matchEntry(headers, candidate);
    if (key == null) return null;
    final bytes = await _entryBytes(headers[key]!);
    if (bytes == null || _tooManyPixels(bytes)) return null;
    try {
      if (img.decodeImage(bytes) == null) return null;
    } catch (_) {
      return null;
    }
    return (bytes: bytes, extension: extension);
  }

  static Future<List<String>> _imagesInCoverPage(
    Map<String, ZipFileHeader> headers,
    String candidate,
  ) async {
    final key = _matchEntry(headers, candidate, exact: true);
    if (key == null) return const <String>[];
    final bytes = await _entryBytes(headers[key]!);
    if (bytes == null) return const <String>[];
    final text = utf8.decode(bytes, allowMalformed: true);
    final found = <String>[];
    for (final pattern in [
      RegExp(r'''<img[^>]+src\s*=\s*["']([^"']+)["']''',
          caseSensitive: false),
      RegExp(r'''<image[^>]+(?:xlink:href|href)\s*=\s*["']([^"']+)["']''',
          caseSensitive: false),
    ]) {
      for (final match in pattern.allMatches(text)) {
        final src = match.group(1);
        if (src != null && src.isNotEmpty && !src.startsWith('data:')) {
          found.add(src);
        }
      }
    }
    return found;
  }

  static Future<String?> _firstOpfText(
      Map<String, ZipFileHeader> headers) async {
    for (final name in headers.keys) {
      if (name.toLowerCase().endsWith('.opf')) {
        return _text(headers, name);
      }
    }
    return null;
  }

  static Future<String?> _text(
      Map<String, ZipFileHeader> headers, String name) async {
    final key = _matchEntry(headers, name, exact: true);
    if (key == null) return null;
    final bytes = await _entryBytes(headers[key]!);
    if (bytes == null) return null;
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Inflate exactly one zip entry. `ZipDirectory.read` only parses headers;
  /// `ZipDecoder` would eagerly inflate everything in the book.
  static Future<Uint8List?> _entryBytes(ZipFileHeader header) async {
    final entry = header.file;
    if (entry == null) return null;
    final size = header.uncompressedSize;
    if (size == null || size <= 0 || size > _maxImageBytes) return null;
    if ((entry.flags & 1) != 0) return null; // encrypted
    final method = entry.compressionMethod;
    if (method != 0 && method != 8) return null; // store / deflate only
    final raw = entry.rawContent;
    if (raw == null) return null;

    Stream<List<int>> chunks() async* {
      while (!raw.isEOS) {
        final available = raw.length;
        // A corrupt entry can report bytes left but never advance. Without
        // this guard the inflate stream spins forever on a truncated file.
        if (available <= 0) break;
        final chunk = raw.readBytes(available.clamp(0, 16384)).toUint8List();
        if (chunk.isEmpty) break;
        yield chunk;
      }
    }

    final builder = BytesBuilder(copy: false);
    final stream = method == 8
        ? chunks().transform(ZLibDecoder(raw: true))
        : chunks();
    await for (final chunk in stream) {
      builder.add(chunk);
      if (builder.length > _maxImageBytes) return null;
    }
    final data = builder.takeBytes();
    return data.isEmpty ? null : data;
  }

  static String? _matchEntry(
    Map<String, ZipFileHeader> headers,
    String name, {
    bool exact = false,
  }) {
    final normalized = _normalize(name);
    if (headers.containsKey(normalized)) return normalized;
    final lower = normalized.toLowerCase();
    for (final key in headers.keys) {
      if (key.toLowerCase() == lower) return key;
    }
    if (exact) return null;
    // Some OPFs omit the directory prefix of the cover file.
    final base = p.posix.basename(lower);
    for (final key in headers.keys) {
      if (p.posix.basename(key).toLowerCase() == base) return key;
    }
    return null;
  }

  static String _resolveHref(String href, String basePath) {
    if (href.contains('://')) return href;
    final dir = p.posix.dirname(basePath);
    return _normalize(dir == '.' ? href : p.posix.join(dir, href));
  }

  /// Normalize a zip entry / OPF href into a zip-root-relative posix path.
  static String _normalize(String path) {
    var value = path.replaceAll('\\', '/');
    final hash = value.indexOf('#');
    if (hash >= 0) value = value.substring(0, hash);
    final query = value.indexOf('?');
    if (query >= 0) value = value.substring(0, query);
    try {
      value = Uri.decodeFull(value);
    } catch (_) {
      // calibre sometimes writes malformed escapes; keep the raw text.
    }
    value = value
        .replaceAll(RegExp(r'%2c', caseSensitive: false), ',')
        .replaceAll(RegExp(r'%3a', caseSensitive: false), ':');
    final parts = <String>[];
    for (final part in value.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
        continue;
      }
      parts.add(part);
    }
    return parts.join('/');
  }

  static String? _imageExtension(String name) {
    final lower = name.toLowerCase();
    if (lower == 'itunesartwork' || lower.endsWith('/itunesartwork')) {
      return 'jpg';
    }
    if (lower.endsWith('.png')) return 'png';
    if (lower.endsWith('.webp')) return 'webp';
    if (lower.endsWith('.gif')) return 'gif';
    // calibre / z-lib exports frequently use JPEG aliases, especially .jfif.
    // Without these, the real cover was treated as an XHTML "cover page", its
    // <img> scan found nothing, and the extractor fell through to an inner
    // illustration (or, when every other image was a tiny "注" icon, to null).
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.jpe') ||
        lower.endsWith('.jif') ||
        lower.endsWith('.jfif')) return 'jpg';
    if (lower.endsWith('.bmp')) return 'bmp';
    // .svg / .xhtml / unknown: handled as a cover page or skipped.
    return null;
  }
}
