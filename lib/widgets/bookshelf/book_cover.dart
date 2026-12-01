import 'dart:io';
import 'dart:math' as math;

import 'package:anx_reader/config/shared_preference_provider.dart';
import 'package:anx_reader/models/book.dart';
import 'package:anx_reader/service/library_files/linked_book_registry.dart';
import 'package:flutter/material.dart';

/// A cover appears at several sizes: shelf grid, folder preview and drag
/// feedback. Quantizing the decode width lets all of them share one cached
/// bitmap per book instead of storing a separate entry for each pixel width.
const _decodeWidthBuckets = <int>[96, 160, 240, 360, 480, 600];

int _quantizedDecodeWidth(int requested) {
  for (final bucket in _decodeWidthBuckets) {
    if (requested <= bucket) return bucket;
  }
  return _decodeWidthBuckets.last;
}

class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.book,
    this.height,
    this.width,
    this.radius,
  });

  final Book book;
  final double? height;
  final double? width;
  final double? radius;

  // Calculate text color based on background brightness
  Color _getContrastColor(Color backgroundColor) {
    final brightness = ThemeData.estimateBrightnessForColor(backgroundColor);
    return brightness == Brightness.dark ? Colors.white : Colors.black;
  }

  @override
  Widget build(BuildContext context) {
    // Only this book's cover/metadata bumps its notifier. The old global
    // version rebuilt every visible tile whenever any cover landed.
    return ValueListenableBuilder<int>(
      valueListenable: LinkedBookRegistry.bookNotifier(book.id),
      builder: (context, _, __) => _buildCover(context),
    );
  }

  Widget _buildCover(BuildContext context) {
    final double effectiveRadius = radius ?? 8;
    final BorderRadius borderRadius = BorderRadius.circular(effectiveRadius);
    // Books registered from a directory are inserted with an empty coverPath.
    // A background extraction fills it later, but the Book held by this widget
    // is still the old snapshot, so prefer the freshly generated file.
    final File file = File(
        LinkedBookRegistry.coverFileFor(book.id) ?? book.coverFullPath);
    // Session cache / database row are enough for a build. existsSync() on
    // every rebuild was a synchronous disk stat for every visible card.
    final bool hasCover = LinkedBookRegistry.hasCover(book);
    if (!hasCover) {
      // Idempotent, capped, and now served by two reusable worker isolates.
      LinkedBookRegistry.requestCover(book);
    }
    // Older file-browser rows carry the file name as their title. Backfill
    // from the EPUB OPF in the background; never overwrites a custom name.
    LinkedBookRegistry.requestMetadata(book);
    final displayTitle = LinkedBookRegistry.titleFor(book) ?? book.title;
    final displayAuthor = LinkedBookRegistry.authorFor(book) ?? book.author;

    Widget child;

    if (hasCover) {
      child = LayoutBuilder(
        builder: (context, constraints) {
          // Decode at the real on-screen size × device pixel ratio. The old
          // fixed 400px decode wasted ~10x pixels on a 120px shelf tile,
          // thrashing the 100MB image cache while scrolling a big library.
          final cellWidth = width ?? constraints.maxWidth;
          final target = _quantizedDecodeWidth(
            (cellWidth * MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(96, 600)
                .toInt(),
          );
          return Container(
            decoration: BoxDecoration(
              image: DecorationImage(
                image: ResizeImage(
                  FileImage(file),
                  width: target,
                  allowUpscaling: false,
                ),
                fit: BoxFit.cover,
              ),
            ),
          );
        },
      );
    } else {
      // Default cover with responsive text and icon
      child = LayoutBuilder(
        builder: (context, constraints) {
          final coverWidth = constraints.maxWidth;

          // Calculate responsive sizes based on width
          final titleFontSize = coverWidth * 0.12;
          final authorFontSize = coverWidth * 0.08;
          final iconSize = coverWidth * 0.8;
          final padding = coverWidth * 0.08;

          final backgroundColor = Colors
              .primaries[displayTitle.hashCode % Colors.primaries.length]
              .shade200;
          final textColor = _getContrastColor(backgroundColor);

          final showTitle = Prefs().showBookTitleOnDefaultCover;
          final showAuthor = Prefs().showAuthorOnDefaultCover;

          return Container(
            color: backgroundColor,
            child: Stack(
              children: [
                // Text content (title at top, author at bottom)
                if (showTitle || showAuthor)
                  Padding(
                    padding: EdgeInsets.all(padding),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Title at top
                        if (showTitle)
                          Text(
                            displayTitle,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: titleFontSize,
                              fontWeight: FontWeight.bold,
                              color: textColor,
                              height: 1.2,
                            ),
                          ),
                        const Spacer(),
                        // Author at bottom
                        if (showAuthor)
                          Text(
                            displayAuthor,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: authorFontSize,
                              fontWeight: FontWeight.w300,
                              color: textColor,
                            ),
                          ),
                      ],
                    ),
                  ),
                // Icon at bottom right corner with rotation
                Positioned(
                  right: -padding * 0.8,
                  bottom: -padding * 0.5,
                  child: Transform.rotate(
                    angle: 15 * math.pi / 180, // 15 degrees in radians
                    child: Icon(
                      Icons.book,
                      size: iconSize,
                      color: textColor.withValues(alpha: 0.1),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    }

    final RoundedSuperellipseBorder borderShape = RoundedSuperellipseBorder(
      borderRadius: borderRadius,
      side: const BorderSide(width: 0.3, color: Colors.grey),
    );

    return SizedBox(
      height: height,
      width: width,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(shape: borderShape),
        child: ClipRSuperellipse(borderRadius: borderRadius, child: child),
      ),
    );
  }
}
