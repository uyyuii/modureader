import 'dart:io';

import 'package:anx_reader/constants/note_annotations.dart';
import 'package:anx_reader/models/book_note.dart';
import 'package:anx_reader/utils/time_to_human.dart';
import 'package:anx_reader/widgets/common/container/filled_container.dart';
import 'package:flutter/material.dart';
import 'package:anx_reader/service/ocr/document_reflow_store.dart';
import 'package:anx_reader/service/notes/excerpt_snapshot_store.dart';
import 'package:anx_reader/l10n/modu_strings.dart';

class BookNoteTile extends StatelessWidget {
  const BookNoteTile({
    super.key,
    required this.note,
    this.onTap,
    this.onLongPress,
    this.onViewOriginal,
    this.trailing,
    this.backgroundColor,
    this.margin = const EdgeInsets.only(bottom: 8),
  });

  final BookNote note;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onViewOriginal;
  final Widget? trailing;
  final Color? backgroundColor;
  final EdgeInsetsGeometry margin;

  Icon _buildIcon(Color color) {
    final match = notesType.where((option) => option.type == note.type);
    if (match.isNotEmpty) {
      return Icon(match.first.icon, color: color);
    }
    return Icon(Icons.bookmark, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final iconColor = note.color.isEmpty
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : Color(int.tryParse('0xaa${note.color}') ?? 0xaa555555);
    final anchor = DocumentReflowAnchor.parse(note.cfi);
    final hasSnapshot = note.excerptSnapshot?.isNotEmpty == true;
    final imageOnly = hasSnapshot && note.content.trim().isEmpty;
    final infoStyle = const TextStyle(
      fontSize: 14,
      color: Colors.grey,
    );

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      behavior: HitTestBehavior.opaque,
      child: FilledContainer(
        color: backgroundColor,
        padding: const EdgeInsets.all(8.0),
        margin: margin,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 10, right: 10, top: 10),
              child: _buildIcon(iconColor),
            ),
            if (hasSnapshot && !imageOnly)
              Padding(
                padding: const EdgeInsets.only(right: 10, top: 4),
                child: _ExcerptThumbnail(
                  relativePath: note.excerptSnapshot!,
                  onTap: onViewOriginal ?? onTap,
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (imageOnly)
                    _ExcerptThumbnail(
                      relativePath: note.excerptSnapshot!,
                      onTap: onViewOriginal ?? onTap,
                      large: true,
                    )
                  else
                    Text(
                      note.content,
                      style: const TextStyle(
                        fontSize: 16,
                      ),
                    ),
                  if (note.readerNote != null && note.readerNote!.isNotEmpty)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 4),
                        IntrinsicHeight(
                          child: Row(
                            children: [
                              const VerticalDivider(
                                thickness: 3,
                              ),
                              Expanded(
                                child: Text(
                                  note.readerNote!,
                                  style: infoStyle.copyWith(
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                      ],
                    ),
                  Divider(
                    indent: 4,
                    height: 3,
                    color: Colors.grey.shade300,
                  ),
                  if (anchor != null && onViewOriginal != null)
                    TextButton.icon(
                        onPressed: onViewOriginal,
                        icon: const Icon(Icons.image_outlined),
                        label: Text(
                            '${ModuStrings.text(context, '查看原图', 'View original')} · ${anchor.page + 1}')),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          note.chapter,
                          style: infoStyle,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        timeToHuman(note.createTime),
                        style: infoStyle,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}


class _ExcerptThumbnail extends StatefulWidget {
  const _ExcerptThumbnail(
      {required this.relativePath, this.onTap, this.large = false});
  final String relativePath;
  final VoidCallback? onTap;

  /// Image-only excerpts have no text, so the crop becomes the main content.
  final bool large;

  @override
  State<_ExcerptThumbnail> createState() => _ExcerptThumbnailState();
}

class _ExcerptThumbnailState extends State<_ExcerptThumbnail> {
  Future<File?>? _file;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ExcerptThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.relativePath != widget.relativePath) _load();
  }

  void _load() {
    _file = NoteExcerptSnapshotStore.resolve(widget.relativePath);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _file,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) return const SizedBox.shrink();
        if (widget.large) {
          return GestureDetector(
            onTap: widget.onTap,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: double.infinity,
                height: 220,
                child: Image.file(
                  file,
                  fit: BoxFit.contain,
                  cacheWidth: 720,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          );
        }
        return GestureDetector(
          onTap: widget.onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.file(
              file,
              width: 96,
              height: 72,
              fit: BoxFit.cover,
              cacheWidth: 192,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        );
      },
    );
  }
}
