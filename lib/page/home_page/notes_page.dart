import 'package:anx_reader/page/search/search_page.dart';
import 'package:anx_reader/utils/app_motion.dart';
import 'package:anx_reader/config/shared_preference_provider.dart';
import 'package:anx_reader/l10n/generated/L10n.dart';
import 'package:anx_reader/widgets/home_navigation_metrics.dart';
import 'package:anx_reader/models/book.dart';
import 'package:anx_reader/page/book_notes_page.dart';
import 'package:anx_reader/providers/notes_page_current_book.dart';
import 'package:anx_reader/providers/notes_statistics.dart';
import 'package:anx_reader/utils/date/convert_seconds.dart';
import 'package:anx_reader/utils/bookshelf_grid_layout.dart';
import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/widgets/bookshelf/book_cover.dart';
import 'package:anx_reader/widgets/common/container/filled_container.dart';
import 'package:anx_reader/widgets/highlight_digit.dart';
import 'package:anx_reader/widgets/tips/notes_tips.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class NotesPage extends ConsumerStatefulWidget {
  const NotesPage({super.key, this.controller});

  final ScrollController? controller;

  @override
  ConsumerState<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends ConsumerState<NotesPage> {
  late final ScrollController _scrollController =
      widget.controller ?? ScrollController();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            const Spacer(),
            if (Prefs().notesLayoutMode == 'grid')
              IconButton(
                key: const ValueKey('notes-grid-settings'),
                tooltip: ModuStrings.text(context, '网格行列', 'Grid rows & columns'),
                icon: const Icon(Icons.tune),
                onPressed: _showNotesGridLayoutSheet,
              ),
            IconButton(
              key: const ValueKey('notes-layout-list'),
              tooltip: ModuStrings.text(context, '按行展示', 'List view'),
              onPressed: () => _setNotesLayoutMode('list'),
              icon: Icon(Icons.view_list_outlined,
                  color: Prefs().notesLayoutMode == 'list'
                      ? Theme.of(context).colorScheme.primary
                      : null),
            ),
            IconButton(
              key: const ValueKey('notes-layout-grid'),
              tooltip: ModuStrings.text(context, '网格展示', 'Grid view'),
              onPressed: () => _setNotesLayoutMode('grid'),
              icon: Icon(Icons.grid_view_outlined,
                  color: Prefs().notesLayoutMode == 'grid'
                      ? Theme.of(context).colorScheme.primary
                      : null),
            ),
            TextButton.icon(
              icon: const Icon(Icons.search),
              label: Text(Localizations.localeOf(context).languageCode == 'zh'
                  ? '搜索笔记'
                  : 'Search notes'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const SearchPage(notesOnly: true))),
            ),
          ]),
        ),
        Expanded(child: LayoutBuilder(
          builder: (context, constraints) {
            if (Prefs().appLayoutMode.usesWideLayout(constraints.maxWidth)) {
              return Row(
                children: [
                  Expanded(
                    flex: 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        notesStatistic(),
                        bookNotesList(false),
                      ],
                    ),
                  ),
                  const VerticalDivider(thickness: 1, width: 1),
                  const Expanded(
                    flex: 2,
                    child: NotesDetail(),
                  ),
                ],
              );
            } else {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  notesStatistic(),
                  bookNotesList(true),
                ],
              );
            }
          },
        )),
      ]),
    );
  }

  void _setNotesLayoutMode(String mode) {
    Prefs().notesLayoutMode = mode;
    setState(() {});
  }

  Future<void> _showNotesGridLayoutSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return StatefulBuilder(builder: (context, setSheetState) {
          String t(String zh, String en) => ModuStrings.text(context, zh, en);
          Widget sliderRow({
            required String label,
            required int value,
            required int max,
            required String valueLabel,
            required ValueChanged<int> onChanged,
          }) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [Text(label), Text(valueLabel)],
                ),
                Slider(
                  value: value.toDouble(),
                  min: 0,
                  max: max.toDouble(),
                  divisions: max,
                  onChanged: (raw) {
                    onChanged(raw.round());
                    setSheetState(() {});
                    if (mounted) setState(() {});
                  },
                ),
              ],
            );
          }

          final columns = Prefs().notesGridColumns;
          final rows = Prefs().notesGridRows;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t('网格行列', 'Grid rows & columns'),
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  sliderRow(
                    label: t('每行列数（0 自动）', 'Columns (0 auto)'),
                    value: columns,
                    max: 10,
                    valueLabel: columns == 0 ? t('自动', 'Auto') : '$columns',
                    onChanged: (value) => Prefs().notesGridColumns = value,
                  ),
                  sliderRow(
                    label: t('可见行数（0 自动）', 'Rows (0 auto)'),
                    value: rows,
                    max: 8,
                    valueLabel:
                        rows == 0 ? t('自然滚动', 'Natural scroll') : '$rows',
                    onChanged: (value) => Prefs().notesGridRows = value,
                  ),
                ],
              ),
            ),
          );
        });
      },
    );
  }

  Widget notesStatistic() {
    final notesStats = ref.watch(notesStatisticsProvider);

    TextStyle digitStyle = const TextStyle(
      fontSize: 24,
      fontWeight: FontWeight.bold,
    );
    TextStyle textStyle =
        const TextStyle(fontSize: 18, fontFamily: 'SourceHanSerif');

    return notesStats.when(
      data: (data) {
        return SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.all(10.0),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              highlightDigit(
                context,
                L10n.of(context).notesNotesAcross(data['numberOfNotes']!),
                textStyle,
                digitStyle,
              ),
              highlightDigit(
                context,
                L10n.of(context).notesBooks(data['numberOfBooks']!),
                textStyle,
                digitStyle,
              ),
            ]),
          ),
        );
      },
      loading: () =>
          const EinkStaticIndicator(child: CircularProgressIndicator()),
      error: (error, stack) => Text('Error: $error'),
    );
  }

  Widget bookNotesList(bool isMobile) {
    final bookIdAndNotes = ref.watch(bookIdAndNotesProvider);

    return bookIdAndNotes.when(
      data: (data) {
        if (data.isEmpty) {
          return const Expanded(child: Center(child: NotesTips()));
        }
        final bottomPadding = 12 +
            MediaQuery.paddingOf(context).bottom +
            HomeNavigationClearance.of(context);
        if (Prefs().notesLayoutMode == 'grid') {
          return Expanded(
            child: LayoutBuilder(builder: (context, constraints) {
              final padding = EdgeInsets.fromLTRB(15, 8, 15, bottomPadding);
              final geometry = resolveBookshelfGridGeometry(
                maxWidth: constraints.maxWidth,
                viewportHeight: constraints.maxHeight.isFinite
                    ? constraints.maxHeight
                    : MediaQuery.sizeOf(context).height,
                padding: padding,
                crossSpacing: 12,
                mainSpacing: 16,
                preferredColumns: Prefs().notesGridColumns,
                rows: Prefs().notesGridRows,
                coverWidth: 130,
                naturalAspectDivisor: 1.75,
              );
              return GridView.builder(
                key: const ValueKey('notes-grid'),
                padding: padding,
                controller: _scrollController,
                cacheExtent: 500,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: geometry.columns,
                  childAspectRatio: geometry.childAspectRatio,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 12,
                ),
                itemCount: data.length,
                itemBuilder: (context, index) => bookNotesGridItem(
                  book: data[index]['book']!,
                  numberOfNotes: data[index]['numberOfNotes']!,
                  isMobile: isMobile,
                  readingTime: data[index]['readingTime']!,
                ),
              );
            }),
          );
        }
        return Expanded(
          child: ListView.builder(
              padding: EdgeInsets.only(bottom: bottomPadding),
              controller: _scrollController,
              itemCount: data.length,
              itemBuilder: (context, index) {
                return bookNotesItem(
                  book: data[index]['book']!,
                  numberOfNotes: data[index]['numberOfNotes']!,
                  isMobile: isMobile,
                  readingTime: data[index]['readingTime']!,
                );
              }),
        );
      },
      loading: () =>
          const EinkStaticIndicator(child: CircularProgressIndicator()),
      error: (error, stack) => Text('Error: $error'),
    );
  }

  void _openNotesBook(Book book, int numberOfNotes, bool isMobile) {
    if (isMobile) {
      Navigator.push(
        context,
        MaterialPageRoute(
            builder: (context) => BookNotesPage(
                  book: book,
                  numberOfNotes: numberOfNotes,
                  isMobile: true,
                )),
      );
    } else {
      ref.read(notesPageCurrentBookProvider.notifier).setData(book, numberOfNotes);
    }
  }

  Widget bookNotesGridItem({
    required Book book,
    required int numberOfNotes,
    required bool isMobile,
    required int readingTime,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openNotesBook(book, numberOfNotes, isMobile),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Hero(
              tag: book.coverFullPath,
              child: Stack(
                fit: StackFit.expand,
                children: [BookCover(book: book)],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            book.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              const Icon(Icons.sticky_note_2_outlined,
                  size: 14, color: Colors.grey),
              const SizedBox(width: 3),
              Expanded(
                child: Text(
                  L10n.of(context).notesNotes(numberOfNotes),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
              Text(
                convertSeconds(readingTime),
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget bookNotesItem({
    required Book book,
    required int numberOfNotes,
    required bool isMobile,
    required int readingTime,
  }) {
    TextStyle digitStyle = const TextStyle(
      fontSize: 28,
      fontWeight: FontWeight.bold,
    );
    TextStyle textStyle = const TextStyle(
      fontSize: 20,
    );
    TextStyle titleStyle = const TextStyle(
      overflow: TextOverflow.ellipsis,
      fontSize: 18,
      fontWeight: FontWeight.bold,
    );
    TextStyle readingTimeStyle = const TextStyle(
      fontSize: 14,
      color: Colors.grey,
    );
    return GestureDetector(
      onTap: () => _openNotesBook(book, numberOfNotes, isMobile),
      child: FilledContainer(
        margin: const EdgeInsets.only(top: 8, left: 15, right: 15),
        padding: const EdgeInsets.all(8.0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  highlightDigit(
                    context,
                    L10n.of(context).notesNotes(numberOfNotes),
                    textStyle,
                    digitStyle,
                  ),
                  const SizedBox(height: 8),
                  Text(book.title, style: titleStyle),
                  const SizedBox(height: 18),
                  // Reading time
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        Icon(Icons.access_time, size: 16, color: Colors.grey),
                        const SizedBox(width: 4),
                        Text(
                          convertSeconds(readingTime),
                          style: readingTimeStyle,
                        ),
                        Text(" | ", style: readingTimeStyle),
                        Icon(Icons.bar_chart, size: 16, color: Colors.grey),
                        const SizedBox(width: 4),
                        Text(
                          '${(book.readingPercentage * 100).toStringAsFixed(1)}%',
                          style: readingTimeStyle,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Expanded(child: SizedBox()),
            Hero(
              tag: isMobile
                  ? book.coverFullPath
                  : '${book.coverFullPath}notMobile',
              child: BookCover(
                book: book,
                height: 130,
                width: 90,
                radius: 20,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class NotesDetail extends ConsumerWidget {
  const NotesDetail({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(notesPageCurrentBookProvider).when(
          data: (current) {
            return BookNotesPage(
                isMobile: false,
                book: current.book,
                numberOfNotes: current.numberOfNotes);
          },
          loading: () =>
              const EinkStaticIndicator(child: CircularProgressIndicator()),
          error: (error, stack) => NotesTips(),
        );
  }
}
