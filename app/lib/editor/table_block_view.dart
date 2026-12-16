import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/text_context_menu.dart';
import '../l10n/app_strings.dart';
import '../markdown/md_render.dart';
import '../model/models.dart';
import '../state/app_state.dart';
import '../theme/onote_theme.dart';
import '../theme/tokens.dart';
import 'wrap_selection.dart';

/// Table block (MEDIA-3). content: { cells: [[String,…],…] }.
/// In edit mode each cell is a field with spreadsheet-style navigation:
/// Tab/Shift+Tab move between cells, arrows move (caret-aware on left/right),
/// Enter adds/moves to the row below, Ctrl+Enter inserts a line break.
class TableBlockView extends StatefulWidget {
  const TableBlockView({super.key, required this.block, required this.app});
  final Block block;
  final AppState app;

  @override
  State<TableBlockView> createState() => _TableBlockViewState();
}

class _CellMove extends Intent {
  const _CellMove(this.dr, this.dc,
      {this.caretAware = false, this.wrap = false});
  final int dr, dc;
  final bool caretAware;
  final bool wrap;
}

class _CellEnter extends Intent {
  const _CellEnter();
}

class _CellBreak extends Intent {
  const _CellBreak();
}

class _TableBlockViewState extends State<TableBlockView> {
  List<List<TextEditingController>> _ctls = [];
  List<List<FocusNode>> _nodes = [];
  int _rows = 0, _cols = 0;

  bool get editing => widget.app.editingBlockId == widget.block.id;

  List<List<String>> get _cells {
    final raw = widget.block.content['cells'];
    if (raw is List && raw.isNotEmpty) {
      final grid = [
        for (final row in raw)
          [for (final c in (row as List)) c?.toString() ?? '']
      ];
      // Normalize to a rectangle. Flutter's Table and our per-cell controllers
      // require a uniform column count; an imported or hand-edited table can be
      // jagged, and a short row would otherwise crash cellWidget with a
      // RangeError. Pad short rows to the widest one.
      final cols = grid.fold(0, (m, r) => r.length > m ? r.length : m);
      for (final r in grid) {
        while (r.length < cols) {
          r.add('');
        }
      }
      return grid;
    }
    return [
      ['', ''],
      ['', ''],
    ];
  }

  /// True once this editing session has pushed an undo snapshot, so a burst of
  /// cell edits collapses into ONE undo step (matching the text/code/math
  /// editors) instead of none. Reset when editing ends.
  bool _undoPushed = false;

  void _write(List<List<String>> cells, {bool structural = false}) {
    // Regression: table writes used to call `markDirty()` without `pushUndo()`,
    // so Ctrl+Z jumped past every table edit to whatever preceded the table.
    // Structural changes (add/remove row or column) always get their own step.
    if (structural || !_undoPushed) {
      widget.app.pushUndo();
      _undoPushed = true;
    }
    widget.block.content['cells'] = cells;
    widget.block.updatedAt = nowMs();
    widget.app.markDirty();
  }

  void _disposeGrid() {
    for (final row in _ctls) {
      for (final c in row) {
        c.dispose();
      }
    }
    for (final row in _nodes) {
      for (final n in row) {
        n.dispose();
      }
    }
    _ctls = [];
    _nodes = [];
  }

  void _ensure(List<List<String>> cells) {
    final rows = cells.length;
    final cols = cells.isEmpty ? 0 : cells[0].length;
    if (rows == _rows && cols == _cols && _ctls.isNotEmpty) {
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          if (!_nodes[r][c].hasFocus && _ctls[r][c].text != cells[r][c]) {
            _ctls[r][c].text = cells[r][c];
          }
        }
      }
      return;
    }
    _disposeGrid();
    _ctls = [
      for (final row in cells)
        [for (final c in row) TextEditingController(text: c)]
    ];
    _nodes = [
      for (final row in cells) [for (final _ in row) FocusNode()]
    ];
    _rows = rows;
    _cols = cols;
  }

  @override
  void dispose() {
    _disposeGrid();
    super.dispose();
  }

  void _focusCell(int r, int c, {bool atEnd = true}) {
    if (r < 0 || c < 0 || r >= _rows || c >= _cols) return;
    _nodes[r][c].requestFocus();
    final ctl = _ctls[r][c];
    ctl.selection =
        TextSelection.collapsed(offset: atEnd ? ctl.text.length : 0);
  }

  Object? _onMove(int r, int c, _CellMove m) {
    final ctl = _ctls[r][c];
    // Caret-aware horizontal: move within the cell until the edge.
    if (m.caretAware) {
      final off = ctl.selection.baseOffset;
      if (m.dc < 0 && off > 0) {
        ctl.selection = TextSelection.collapsed(offset: off - 1);
        return null;
      }
      if (m.dc > 0 && off < ctl.text.length) {
        ctl.selection = TextSelection.collapsed(offset: off + 1);
        return null;
      }
    }
    var nr = r + m.dr, nc = c + m.dc;
    if (m.wrap) {
      if (nc >= _cols) {
        nc = 0;
        nr = r + 1;
        // Tab in the last cell adds a row, as in every spreadsheet (C4).
        if (nr >= _rows) {
          _write(_cells..add(List.filled(_cols, '', growable: true)),
              structural: true);
          setState(() {});
          WidgetsBinding.instance
              .addPostFrameCallback((_) => _focusCell(nr, 0));
          return null;
        }
      } else if (nc < 0) {
        nc = _cols - 1;
        nr = r - 1;
      }
    }
    _focusCell(nr, nc, atEnd: m.dc <= 0);
    return null;
  }

  /// Insert or delete a row or column from a cell's right-click menu (C4).
  void _structure(String action, int r, int c) {
    final cells = _cells;
    final rows = cells.length, cols = cells[0].length;
    switch (action) {
      case 'rowAbove' || 'rowBelow':
        cells.insert(action == 'rowAbove' ? r : r + 1,
            List.filled(cols, '', growable: true));
      case 'colLeft' || 'colRight':
        for (final row in cells) {
          row.insert(action == 'colLeft' ? c : c + 1, '');
        }
        _dropWidths();
      case 'deleteRow':
        if (rows <= 1) return;
        cells.removeAt(r);
      case 'deleteCol':
        if (cols <= 1) return;
        for (final row in cells) {
          row.removeAt(c);
        }
        _dropWidths();
    }
    _write(cells, structural: true);
    setState(() {});
  }

  void _dropWidths() => widget.block.content.remove('colWidths');

  /// The cell a click landed in gets the caret, so a click into a table is
  /// typing in that cell (C4).
  void _focusClickedCell() {
    final at = widget.app.pendingCaretGlobal;
    if (at == null || !editing) return;
    widget.app.pendingCaretGlobal = null;
    for (var r = 0; r < _rows; r++) {
      for (var c = 0; c < _cols; c++) {
        final box = _nodes[r][c].context?.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) continue;
        final cell = box.localToGlobal(Offset.zero) & box.size;
        if (cell.inflate(6).contains(at)) {
          _focusCell(r, c);
          return;
        }
      }
    }
  }

  /// Column shares while a border is being dragged (C5).
  List<double>? _dragFlex;

  List<double> _flex(int cols) {
    final stored = widget.block.content['colWidths'];
    if (stored is List &&
        stored.length == cols &&
        stored.every((w) => w is num && w > 1)) {
      return [for (final w in stored) (w as num).toDouble()];
    }
    return List.filled(cols, 100.0);
  }

  Object? _onEnter(int r, int c) {
    if (r == _rows - 1) {
      final cells = _cells..add(List.filled(_cols, '', growable: true));
      _write(cells);
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusCell(r + 1, c));
    } else {
      _focusCell(r + 1, c);
    }
    return null;
  }

  Object? _onBreak(int r, int c) {
    final ctl = _ctls[r][c];
    final sel = ctl.selection;
    final at = sel.isValid ? sel.start : ctl.text.length;
    final end = sel.isValid ? sel.end : ctl.text.length;
    ctl.text = ctl.text.replaceRange(at, end, '\n');
    ctl.selection = TextSelection.collapsed(offset: at + 1);
    final cells = _cells;
    cells[r][c] = ctl.text;
    _write(cells);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tableScale =
        (widget.block.content['tableScale'] as num?)?.toDouble() ?? 1;
    final cells = _cells;
    final rows = cells.length;
    final cols = cells.isEmpty ? 0 : cells[0].length;
    final border = dark ? OnoteColors.night300 : OnoteColors.paper300;
    final headerFill = dark ? OnoteColors.night100 : OnoteColors.paper100;

    if (editing) {
      _ensure(cells);
      if (widget.app.pendingCaretGlobal != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusClickedCell();
        });
      }
    } else if (_undoPushed) {
      // Editing ended: the next session starts a new undo step.
      _undoPushed = false;
    }

    Widget cellWidget(int r, int c) {
      final style = TextStyle(
          fontSize: 13 * tableScale,
          fontWeight: r == 0 ? FontWeight.w600 : FontWeight.w400,
          color: dark ? OnoteColors.moon100 : OnoteColors.graphite700);
      if (!editing) {
        // Through the shared inline renderer, not a bare Text (open finding
        // since v0.18 §13.6): a formula table's $x^2$ used to show its dollar
        // signs and backslashes literally when read, and **bold** kept its
        // asterisks — table cells were the one read view that skipped the
        // Markdown grammar every text block already renders. The raw source
        // still shows while the cell is being edited, same as text blocks.
        return Container(
          constraints: BoxConstraints(
              minHeight: widget.block.h == null
                  ? 30 * tableScale
                  : (widget.block.h! / rows)
                      .clamp(30 * tableScale, double.infinity)),
          padding: EdgeInsets.symmetric(
              horizontal: OnoteSpace.x4 * tableScale, vertical: 6 * tableScale),
          color: r == 0 ? headerFill : null,
          child: cells[r][c].contains('](sha256:')
              ? MarkdownView(
                  text: cells[r][c],
                  baseStyle: style,
                  imageResolver: (src) =>
                      src.startsWith('sha256:') ? widget.app.blob(src) : null,
                )
              : Text.rich(
                  TextSpan(
                      children: inlineSpans(
                          cells[r][c].isEmpty ? ' ' : cells[r][c], style, dark)),
                  style: style,
                ),
        );
      }
      return Container(
        constraints: BoxConstraints(
            minHeight: widget.block.h == null
                ? 30 * tableScale
                : ((widget.block.h! - 40) / rows)
                    .clamp(30 * tableScale, double.infinity)),
        color: r == 0 ? headerFill : null,
        padding: EdgeInsets.symmetric(horizontal: 6 * tableScale),
        child: Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.tab):
                _CellMove(0, 1, wrap: true),
            SingleActivator(LogicalKeyboardKey.tab, shift: true):
                _CellMove(0, -1, wrap: true),
            SingleActivator(LogicalKeyboardKey.arrowUp): _CellMove(-1, 0),
            SingleActivator(LogicalKeyboardKey.arrowDown): _CellMove(1, 0),
            SingleActivator(LogicalKeyboardKey.arrowLeft):
                _CellMove(0, -1, caretAware: true),
            SingleActivator(LogicalKeyboardKey.arrowRight):
                _CellMove(0, 1, caretAware: true),
            SingleActivator(LogicalKeyboardKey.enter): _CellEnter(),
            SingleActivator(LogicalKeyboardKey.enter, control: true):
                _CellBreak(),
          },
          child: Actions(
            actions: {
              _CellMove:
                  CallbackAction<_CellMove>(onInvoke: (i) => _onMove(r, c, i)),
              _CellEnter:
                  CallbackAction<_CellEnter>(onInvoke: (_) => _onEnter(r, c)),
              _CellBreak:
                  CallbackAction<_CellBreak>(onInvoke: (_) => _onBreak(r, c)),
            },
            child: TextField(
              controller: _ctls[r][c],
              focusNode: _nodes[r][c],
              style: style,
              maxLines: null,
              // Wrap-on-selection, same as every other content field.
              inputFormatters: const [
                WrapSelectionFormatter(
                    pairs: WrapSelectionFormatter.bracketPairs,
                    autoCloseFences: false)
              ],
              decoration: OnoteInput.bare.copyWith(
                  contentPadding:
                      EdgeInsets.symmetric(vertical: 6 * tableScale)),
              // Right-click: the usual cut/copy/paste plus rows and columns.
              contextMenuBuilder: (context, editable) {
                ContextMenuButtonItem item(String label, String action) =>
                    ContextMenuButtonItem(
                      label: tr(context, label),
                      onPressed: () {
                        ContextMenuController.removeAny();
                        _structure(action, r, c);
                      },
                    );
                return onoteTextContextMenu(
                  context,
                  editable,
                  [
                    ...editable.contextMenuButtonItems,
                    item('Insert row above', 'rowAbove'),
                    item('Insert row below', 'rowBelow'),
                    item('Insert column left', 'colLeft'),
                    item('Insert column right', 'colRight'),
                    if (rows > 1) item('Delete row', 'deleteRow'),
                    if (cols > 1) item('Delete column', 'deleteCol'),
                  ],
                );
              },
              onChanged: (v) {
                final cur = _cells;
                cur[r][c] = v;
                _write(cur);
              },
            ),
          ),
        ),
      );
    }

    // Imported tables carry OneNote's own per-column widths; honour them
    // exactly. A flex share each (the default) made every column equal, so an
    // imported table was the wrong shape and ran into its neighbours.
    final flex = _dragFlex ?? _flex(cols);
    final grid = Table(
      border: TableBorder.all(color: border, width: 1),
      columnWidths: {
        for (var c = 0; c < cols; c++) c: FlexColumnWidth(flex[c]),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        for (var r = 0; r < rows; r++)
          TableRow(children: [for (var c = 0; c < cols; c++) cellWidget(r, c)]),
      ],
    );
    // Column borders can be dragged whether or not the table is open (C5).
    final table = cols < 2
        ? grid
        : LayoutBuilder(builder: (context, box) {
            final total = flex.fold(0.0, (a, b) => a + b);
            final perPx = total / box.maxWidth;
            var x = 0.0;
            final handles = <Widget>[];
            for (var c = 0; c < cols - 1; c++) {
              x += flex[c] / total * box.maxWidth;
              handles.add(Positioned(
                left: x - 4,
                top: 0,
                bottom: 0,
                width: 8,
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeColumn,
                  child: GestureDetector(
                    key: ValueKey('colBorder$c'),
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (_) =>
                        setState(() => _dragFlex = [...flex]),
                    onHorizontalDragUpdate: (d) => setState(() {
                      final f = _dragFlex!;
                      final min = 30 * perPx;
                      final move = (d.delta.dx * perPx)
                          .clamp(min - f[c], f[c + 1] - min);
                      f[c] += move;
                      f[c + 1] -= move;
                    }),
                    onHorizontalDragEnd: (_) {
                      final f = _dragFlex!;
                      _dragFlex = null;
                      widget.block.content['colWidths'] = f;
                      _write(_cells, structural: true);
                      setState(() {});
                    },
                  ),
                ),
              ));
            }
            return Stack(children: [grid, ...handles]);
          });

    if (!editing) return table;

    Widget ctlBtn(IconData icon, String tip, VoidCallback fn) => IconButton(
          icon: Icon(icon, size: 16),
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          onPressed: fn,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        table,
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(children: [
            ctlBtn(Icons.add, 'Add row', () {
              _write(_cells..add(List.filled(cols, '', growable: true)),
                  structural: true);
              setState(() {});
            }),
            ctlBtn(Icons.remove, 'Remove row', () {
              if (rows <= 1) return;
              _write(_cells..removeLast(), structural: true);
              setState(() {});
            }),
            const SizedBox(width: 8),
            ctlBtn(Icons.view_column_outlined, 'Add column', () {
              _write([for (final row in _cells) row..add('')],
                  structural: true);
              setState(() {});
            }),
            ctlBtn(Icons.view_column, 'Remove column', () {
              if (cols <= 1) return;
              _write([for (final row in _cells) row..removeLast()],
                  structural: true);
              setState(() {});
            }),
          ]),
        ),
      ],
    );
  }
}
