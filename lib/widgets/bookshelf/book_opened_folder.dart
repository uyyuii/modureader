import 'dart:math' as math;
import 'package:anx_reader/config/shared_preference_provider.dart';
import 'package:anx_reader/l10n/generated/L10n.dart';
import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/models/book.dart';
import 'package:anx_reader/providers/book_list.dart';
import 'package:anx_reader/providers/bookshelf_pins.dart';
import 'package:anx_reader/providers/tb_groups.dart';
import 'package:anx_reader/utils/bookshelf_grid_layout.dart';
import 'package:anx_reader/widgets/bookshelf/book_item.dart';
import 'package:anx_reader/widgets/bookshelf/book_selection_actions.dart';
import 'package:anx_reader/widgets/bookshelf/folder_pin_menu.dart';
import 'package:anx_reader/widgets/bookshelf/selection_chrome_switcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class BookOpenedFolder extends ConsumerStatefulWidget {
  const BookOpenedFolder({
    super.key,
    required this.books,
    required this.groupName,
  });

  final List<Book> books;
  final String groupName;

  @override
  ConsumerState<BookOpenedFolder> createState() => _BookOpenedFolderState();
}

class _BookOpenedFolderState extends ConsumerState<BookOpenedFolder> {
  bool isEditing = false;
  bool isEditingName = false;
  bool selectionMode = false;
  final selectedIds = <int>{};
  List<Book> books = [];
  // Sorting used to run inside build(), so every unrelated rebuild re-sorted
  // the whole folder with pinyin conversion. Keep it data-driven instead.
  List<Book> _sortedBooks = [];
  late TextEditingController _nameController;
  String currentGroupName = "";
  bool _movingOut = false;
  String? _moveError;

  Future<void> _moveOut(List<Book> dragged) async {
    if (_movingOut) return;
    final ids = dragged.map((book) => book.id).toSet();
    setState(() {
      _movingOut = true;
      _moveError = null;
    });
    try {
      await ref
          .read(bookListProvider.notifier)
          .moveBooksToFolder(ids, groupId: 0);
      if (!mounted) return;
      setState(() {
        books.removeWhere((entry) => ids.contains(entry.id));
        selectedIds.removeAll(ids);
        _applySort();
        _movingOut = false;
      });
      if (books.isEmpty) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _movingOut = false;
        _moveError = ModuStrings.text(
            context, '移出失败，请重试', 'Could not move the book. Please try again.');
      });
    }
  }

  Widget _shelfDropTarget({required bool outside}) => DragTarget<List<Book>>(
        key: ValueKey(outside ? 'folder-outside-drop' : 'folder-shelf-drop'),
        onWillAcceptWithDetails: (details) =>
            !_movingOut &&
            details.data.isNotEmpty &&
            details.data
                .every((dragged) => books.any((book) => book.id == dragged.id)),
        onAcceptWithDetails: (details) => _moveOut(details.data),
        builder: (context, candidates, _) => outside
            ? GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                child: ColoredBox(
                  color: candidates.isEmpty
                      ? Colors.transparent
                      : Theme.of(context).colorScheme.primary.withAlpha(30),
                ),
              )
            : Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: candidates.isEmpty
                      ? Theme.of(context).colorScheme.surface
                      : Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                  border:
                      Border.all(color: Theme.of(context).colorScheme.outline),
                ),
                child: Text(ModuStrings.text(context, '拖到这里或文件夹外，移回书架',
                    'Drop here or outside the folder to move to the shelf')),
              ),
      );

  void _applySort() {
    if (books.isEmpty) {
      _sortedBooks = books;
      return;
    }
    _sortedBooks = applyBookshelfPins(
      [BookList().sortBooks(List.of(books))],
      ref.read(bookshelfPinsProvider),
    ).single;
  }

  /// After a batch delete or move, drop the affected books from this folder's
  /// local list, leave multi-select, and stay in the folder instead of popping
  /// back to the big shelf.
  void _removeSelectedAndStay() {
    final removed = selectedIds.toSet();
    setState(() {
      books.removeWhere((book) => removed.contains(book.id));
      selectedIds.clear();
      selectionMode = false;
      _applySort();
    });
  }

  /// Moving every book out empties the folder and deletes it, so there is
  /// nothing left to browse. Partial moves still keep the folder open.
  void _removeSelectedAndPopIfFolderEmpty() {
    _removeSelectedAndStay();
    if (books.isEmpty && mounted) Navigator.of(context).pop();
  }

  @override
  void initState() {
    super.initState();
    books = List.of(widget.books);
    _applySort();
    currentGroupName = widget.groupName;
    _nameController = TextEditingController(text: currentGroupName);
    // The shelf-provider listener lives in build() only. Registering a second
    // one here made every move/delete sort and rebuild the whole folder twice,
    // which stuttered and heated the phone.
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _updateGroupName() async {
    if (books.isEmpty) return;

    final groupId = books.first.groupId;
    if (groupId <= 0) return;

    try {
      final group = await ref.read(groupDaoProvider.notifier).getGroup(groupId);
      if (group == null) return;
      final updatedGroup = group.copyWith(name: _nameController.text);
      await ref.read(groupDaoProvider.notifier).updateGroup(updatedGroup);

      setState(() {
        currentGroupName = _nameController.text;
        isEditingName = false;
      });
    } catch (e) {
      // Handle error
      setState(() {
        isEditingName = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(bookListProvider, (_, next) {
      if (next.isLoading || !next.hasValue || next.hasError) return;
      final groupId = widget.books.first.groupId;
      final latest = next.requireValue
          .expand((group) => group)
          .where((book) => book.groupId == groupId)
          .toList();
      // Skip the rebuild entirely when this folder's book ids are unchanged
      // (e.g. a sync refresh or a move in a different folder). Comparing ids
      // avoids re-sorting and repainting the grid for unrelated updates.
      final liveIds = latest.map((book) => book.id).toSet();
      if (liveIds.length == books.length &&
          liveIds.every(books.map((book) => book.id).contains)) {
        return;
      }
      setState(() {
        books = latest;
        selectedIds.retainAll(liveIds);
        _applySort();
      });
    });
    ref.listen(bookshelfPinsProvider, (_, __) {
      if (!mounted) return;
      setState(_applySort);
    });
    final media = MediaQuery.of(context);
    const outerInset = 12.0;
    const contentInset = 12.0;
    const horizontalInsets = 2 * (outerInset + contentInset);
    const gridCrossSpacing = 10.0;
    const gridMainSpacing = 10.0;
    final availableWidth = math.max(
        0.0,
        math.min(520.0,
            media.size.width - media.padding.horizontal - horizontalInsets));
    final coverWidth = Prefs().bookCoverWidth.clamp(80.0, 260.0);
    // Honour the shelf's column/row settings inside folders too. With 0
    // columns we keep the original cover-width derivation verbatim; a
    // configured value wins (the old min(..., books.length) clamp used to
    // swallow it).
    final preferredColumns = Prefs().bookshelfGridColumns;
    final autoColumns = math.max(
        1,
        math.min(math.max(2, books.length),
            ((availableWidth + horizontalInsets) / coverWidth).floor()));
    final columns = preferredColumns > 0 ? preferredColumns : autoColumns;
    // contentWidth must follow columns, otherwise the SizedBox and the grid
    // disagree and cards overflow or leave a wide empty gutter.
    final contentWidth = math.min(availableWidth,
        math.max(240.0,
            columns * coverWidth + (columns - 1) * gridCrossSpacing));
    // The dialog has no fixed viewport, so derive the row height from a
    // bounded fraction of the screen. The shared helper keeps this formula
    // identical to the shelf page; rows == 0 restores the original 1 / 2.2
    // card ratio (via naturalAspectDivisor) so the default look is unchanged.
    final geometry = resolveBookshelfGridGeometry(
      maxWidth: contentWidth,
      viewportHeight: math.min(media.size.height * 0.55, 560.0),
      padding: EdgeInsets.zero,
      crossSpacing: gridCrossSpacing,
      mainSpacing: gridMainSpacing,
      preferredColumns: columns,
      rows: Prefs().bookshelfGridRows,
      coverWidth: coverWidth,
      naturalAspectDivisor: 2.2,
    );
    final dialog = AlertDialog(
      // OHOS defaults to an outer scroll view; the grid needs bounded height.
      scrollable: false,
      // Keep the surface width fixed when the action area swaps between its
      // short ordinary row and the taller selection controls.
      constraints:
          BoxConstraints.tightFor(width: math.max(280.0, contentWidth + 24.0)),
      insetPadding: const EdgeInsets.all(outerInset),
      contentPadding:
          const EdgeInsets.fromLTRB(contentInset, 12, contentInset, 20),
      actionsPadding:
          const EdgeInsets.fromLTRB(contentInset, 0, contentInset, 16),
      title: SelectionChromeSwitcher(
        key: const ValueKey('folder-title-chrome'),
        selectionMode: selectionMode,
        normal: isEditingName
            ? Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _nameController,
                      decoration: InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                      autofocus: true,
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.check),
                    onPressed: _updateGroupName,
                  ),
                  IconButton(
                    icon: Icon(Icons.close),
                    onPressed: () {
                      setState(() {
                        _nameController.text = currentGroupName;
                        isEditingName = false;
                      });
                    },
                  ),
                ],
              )
            : Tooltip(
                // AlertDialog.title is not a Flex parent. Wrapping this in
                // Flexible threw "Incorrect use of ParentDataWidget" and
                // left the whole folder dialog blank/gray on Android.
                message: currentGroupName,
                child: TextButton(
                  onPressed: () {
                    setState(() {
                      isEditingName = true;
                    });
                  },
                  child: Text(
                    currentGroupName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      height: 1.15,
                    ),
                  ),
                ),
              ),
        selection: Text(ModuStrings.format(
            context, '已选 {count} 本', '{count} books selected',
            values: {'count': selectedIds.length})),
        duration: const Duration(milliseconds: 160),
        reverseDuration: const Duration(milliseconds: 140),
        normalCurve: SelectionChromeSwitcher.headerNormalCurve,
        selectionCurve: SelectionChromeSwitcher.headerSelectionCurve,
        normalOffset: const Offset(0, -2),
        selectionOffset: const Offset(0, -4),
        alignment: Alignment.centerLeft,
      ),
      content: SizedBox(
        width: contentWidth,
        child: GridView.builder(
            shrinkWrap: true,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: geometry.columns,
              childAspectRatio: geometry.childAspectRatio,
              crossAxisSpacing: gridCrossSpacing,
              mainAxisSpacing: gridMainSpacing,
            ),
            itemCount: _sortedBooks.length,
            itemBuilder: (context, index) => Stack(
                  children: [
                    BookItem(
                      key: ValueKey(_sortedBooks[index].id),
                      book: _sortedBooks[index],
                      selectionMode: selectionMode,
                      selected: selectedIds.contains(_sortedBooks[index].id),
                      dragBooks: books
                          .where((book) => selectedIds.contains(book.id))
                          .toList(),
                      onSelectionChanged: (book, selected) {
                        setState(() {
                          selectionMode = true;
                          isEditing = false;
                          isEditingName = false;
                          if (selected) {
                            selectedIds.add(book.id);
                          } else {
                            selectedIds.remove(book.id);
                          }
                        });
                      },
                    ),
                    isEditing
                        ? Positioned(
                            right: 0,
                            top: 0,
                            child: IconButton(
                              onPressed: () => _moveOut([_sortedBooks[index]]),
                              icon: const Icon(
                                Icons.remove_circle,
                                size: 30,
                                color: Colors.red,
                              ),
                            ),
                          )
                        : Container(),
                  ],
                )),
      ),
      actions: [
        SizedBox(
          width: contentWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.4),
            child: SingleChildScrollView(
                child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: [
                if (_moveError != null)
                  Text(_moveError!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                if (_movingOut) const LinearProgressIndicator(),
                SizedBox(
                  width: contentWidth,
                  child: SelectionChromeSwitcher(
                    key: const ValueKey('folder-actions-chrome'),
                    selectionMode: selectionMode,
                    normal: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (books.isNotEmpty)
                          FolderPinMenu(groupId: books.first.groupId),
                        TextButton(
                            onPressed: books.isEmpty
                                ? null
                                : () {
                                    ref
                                        .read(bookListProvider.notifier)
                                        .dissolveGroup(books);
                                    Navigator.pop(context);
                                  },
                            child: Text(L10n.of(context).commonDissolve)),
                        TextButton(
                            onPressed: () {
                              isEditing = !isEditing;
                              setState(() {});
                            },
                            child: Text(isEditing
                                ? L10n.of(context).commonCancel
                                : L10n.of(context).commonEdit)),
                      ],
                    ),
                    selection: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        _shelfDropTarget(outside: false),
                        TextButton(
                          onPressed: () => setState(() {
                            if (selectedIds.length == books.length) {
                              selectedIds.clear();
                            } else {
                              selectedIds.addAll(books.map((book) => book.id));
                            }
                          }),
                          child: Text(selectedIds.length == books.length
                              ? ModuStrings.text(
                                  context, '取消全选', 'Deselect all')
                              : ModuStrings.text(context, '全选', 'Select all')),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            selectionMode = false;
                            selectedIds.clear();
                          }),
                          child: Text(L10n.of(context).commonCancel),
                        ),
                        BookSelectionActions(
                          books: books
                              .where((book) => selectedIds.contains(book.id))
                              .toList(),
                          onCompleted: () => Navigator.pop(context),
                          onDeleted: _removeSelectedAndStay,
                          onMoved: _removeSelectedAndPopIfFolderEmpty,
                        ),
                      ],
                    ),
                    duration: const Duration(milliseconds: 220),
                    reverseDuration: const Duration(milliseconds: 160),
                    normalOffset: const Offset(0, 2),
                    selectionOffset: const Offset(0, 6),
                    alignment: Alignment.topRight,
                  ),
                ),
              ],
            )),
          ),
        )
      ],
    );

    return PopScope(
      // Any transient editing state inside the folder must be consumed by the
      // back gesture before the folder dialog itself is popped. Priority:
      // multi-select > edit mode > rename mode. This mirrors BookshelfPage's
      // own PopScope so both levels behave the same way.
      canPop: !_movingOut && !selectionMode && !isEditing && !isEditingName,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || _movingOut || !mounted) return;
        if (selectionMode) {
          setState(() {
            selectionMode = false;
            selectedIds.clear();
          });
          return;
        }
        if (isEditing) {
          setState(() => isEditing = false);
          return;
        }
        if (isEditingName) {
          setState(() {
            _nameController.text = currentGroupName;
            isEditingName = false;
          });
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          _shelfDropTarget(outside: true),
          AbsorbPointer(absorbing: _movingOut, child: dialog),
        ],
      ),
    );
  }
}
