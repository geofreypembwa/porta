import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/keep_awake.dart';
import '../document_services.dart';
import '../../../shared/text_prompt_dialog.dart';
import '../../files/file_access.dart';
import '../../viewers/reader_shell.dart';
import '../../viewers/viewer_chrome.dart';
import '../domain/document_format.dart';
import '../domain/document_item.dart';
import '../reading_tracker.dart';
import '../simple/compound_file.dart';
import 'delimited_reader.dart';
import 'open_workbook.dart';
import 'sheet_model.dart';
import 'spreadsheet_grid.dart';
import 'xlsx_reader.dart';
import '../../../shared/messages.dart';

const workbookMaxBytes = 64 << 20;

/// PORTA's read-only spreadsheet viewer for XLSX/XLSM workbooks and CSV/TSV
/// tables. Cells are read sparsely on a background isolate, so large or
/// sparse sheets open without allocating a dense grid, and a chart or image
/// that cannot be drawn never stops the cells from showing.
class SpreadsheetScreen extends StatefulWidget {
  const SpreadsheetScreen({
    super.key,
    required this.file,
    this.delimited = false,
  });

  final SelectedFile file;

  /// CSV or TSV rather than a workbook.
  final bool delimited;

  @override
  State<SpreadsheetScreen> createState() => _SpreadsheetScreenState();
}

class _SpreadsheetScreenState extends State<SpreadsheetScreen> {
  final _grid = GridController();
  final _focus = FocusNode(debugLabel: 'Spreadsheet');
  ReadingTracker? _tracker;
  Workbook? _workbook;
  DelimitedTable? _table;
  List<SheetEntry> _sheets = const [];
  int _sheetIndex = 0;
  Worksheet? _sheet;
  String? _error;
  String? _sheetError;
  bool _loadingSheet = false;
  int _generation = 0;
  (int, int)? _selected;

  // Find.
  bool _finding = false;
  final _findFocus = FocusNode();
  bool _formulas = false;
  String _query = '';
  List<int> _matches = const [];
  int _match = 0;

  String get _format {
    final ext = extensionOf(widget.file.details.name);
    if (widget.delimited) return (ext ?? 'CSV').toUpperCase();
    if (const {
      'xlsx',
      'xlsm',
      'xltx',
      'xltm',
      'xls',
      'xlt',
      'ods',
      'ots',
    }.contains(ext)) {
      return ext!.toUpperCase();
    }
    return 'XLSX';
  }

  @override
  void initState() {
    super.initState();
    _tracker = ReadingTracker.of(context, widget.file);
    unawaited(_load());
  }

  @override
  void dispose() {
    _findFocus.dispose();
    _generation++;
    _tracker?.close();
    _focus.dispose();
    _grid.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final bytes = await widget.file.access.readAll(
        maxBytes: widget.delimited ? delimitedMaxBytes : workbookMaxBytes,
      );
      if (!mounted) return;
      if (widget.delimited) {
        final table = await readDelimited(
          bytes,
          extension: extensionOf(widget.file.details.name),
        );
        if (!mounted) return;
        setState(() {
          _table = table;
          _sheets = const [SheetEntry('Table', null)];
          _sheet = table.sheet;
          _selected = (0, 0);
        });
        _offerResume();
        return;
      }
      final workbook = await openWorkbook(bytes);
      if (!mounted) return;
      final sheets = workbook.visibleSheets;
      if (sheets.isEmpty) {
        setState(() => _error = 'This workbook has no visible sheets.');
        return;
      }
      setState(() {
        _workbook = workbook;
        _sheets = sheets;
      });
      await _showSheet(0);
      _offerResume();
    } on FileReadException catch (error) {
      _fail(
        error.failure == FileReadFailure.tooLarge
            ? 'This file is larger than PORTA can open (${widget.delimited ? '32' : '64'} MB).'
            : 'PORTA could not read this file. Choose it again.',
      );
    } on XlsxException catch (error) {
      _fail(error.problem.message);
    } on SimpleViewException catch (error) {
      _fail(error.problem.message);
    } on Object {
      _fail('PORTA could not open this workbook.');
    }
  }

  void _fail(String message) {
    if (mounted) setState(() => _error = message);
  }

  void _offerResume() {
    final tracker = _tracker;
    if (tracker == null || !mounted) return;
    tracker.offerResume(context, (position) {
      if (position.unit != PositionUnit.sheet) return;
      final cell = position.detail == null
          ? null
          : parseCellAddress(position.detail!);
      if (position.index < _sheets.length && position.index != _sheetIndex) {
        unawaited(_showSheet(position.index, select: cell));
      } else if (cell != null) {
        _select(cell);
      }
    });
  }

  Future<void> _showSheet(int index, {(int, int)? select}) async {
    final workbook = _workbook;
    if (workbook == null) return;
    final generation = ++_generation;
    setState(() {
      _sheetIndex = index;
      _loadingSheet = true;
      _sheetError = null;
      _matches = const [];
    });
    try {
      final sheet = await workbook.readSheet(_sheets[index]);
      if (!mounted || generation != _generation) return;
      setState(() {
        _sheet = sheet;
        _loadingSheet = false;
        _selected = select ?? (sheet.frozenRows, sheet.frozenColumns);
      });
      if (_finding) _search(_query);
      if (select != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _grid.reveal(select.$1, select.$2);
        });
      }
      _remember();
    } on XlsxException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _sheet = null;
        _loadingSheet = false;
        _sheetError =
            '“${_sheets[index].name}” could not be shown. ${error.problem.message}';
      });
    } on Object {
      if (!mounted || generation != _generation) return;
      setState(() {
        _sheet = null;
        _loadingSheet = false;
        _sheetError = '“${_sheets[index].name}” could not be shown.';
      });
    }
  }

  void _remember() {
    final selected = _selected;
    _tracker?.update(
      PositionUnit.sheet,
      _sheetIndex,
      total: _sheets.length,
      detail: selected == null ? null : cellAddress(selected.$1, selected.$2),
    );
  }

  void _select((int, int) cell, {bool reveal = true}) {
    final sheet = _sheet;
    if (sheet == null) return;
    final row = cell.$1.clamp(0, maxRows - 1);
    final column = cell.$2.clamp(0, maxColumns - 1);
    setState(() => _selected = (row, column));
    if (reveal) _grid.reveal(row, column);
    _remember();
  }

  void _move(int rows, int columns) {
    final selected = _selected ?? (0, 0);
    _select((selected.$1 + rows, selected.$2 + columns));
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final control =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final key = event.logicalKey;
    if (control && key == LogicalKeyboardKey.keyF) {
      setState(() => _finding = true);
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyG) {
      unawaited(_goTo());
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyC) {
      _copy(formatted: true);
      return KeyEventResult.handled;
    }
    final move = switch (key) {
      LogicalKeyboardKey.arrowUp => (-1, 0),
      LogicalKeyboardKey.arrowDown => (1, 0),
      LogicalKeyboardKey.arrowLeft => (0, -1),
      LogicalKeyboardKey.arrowRight => (0, 1),
      LogicalKeyboardKey.pageDown => (20, 0),
      LogicalKeyboardKey.pageUp => (-20, 0),
      _ => null,
    };
    if (move != null) {
      _move(move.$1, move.$2);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.numpadAdd) {
      _grid.zoomBy(1.2);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _grid.zoomBy(1 / 1.2);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _goTo() async {
    final text = await showTextPrompt(
      context,
      title: 'Go to cell',
      label: 'Cell, such as B12',
      action: 'Go',
      maxLength: 12,
    );
    if (text == null || !mounted) return;
    final cell = parseCellAddress(text);
    if (cell == null) {
      _message(
        '“$text” is not a cell address. Use a column letter and row number, such as B12.',
      );
      return;
    }
    _select(cell);
  }

  void _search(String query) {
    final sheet = _sheet;
    final needle = query.trim().toLowerCase();
    if (sheet == null || needle.isEmpty) {
      setState(() {
        _query = query;
        _matches = const [];
      });
      return;
    }
    final matches = [
      for (final MapEntry(:key, :value) in sheet.cells.entries)
        if (value.text.toLowerCase().contains(needle) ||
            _formulas &&
                (value.formula?.toLowerCase().contains(needle) ?? false))
          key,
    ]..sort();
    setState(() {
      _query = query;
      _matches = matches;
      _match = 0;
    });
    if (matches.isNotEmpty) {
      _select((keyRow(matches.first), keyColumn(matches.first)));
    }
  }

  void _step(int by) {
    if (_matches.isEmpty) return;
    setState(() => _match = (_match + by) % _matches.length);
    final key = _matches[_match];
    _select((keyRow(key), keyColumn(key)));
  }

  void _copy({required bool formatted}) {
    final selected = _selected;
    final cell = selected == null
        ? null
        : _sheet?.cell(selected.$1, selected.$2);
    if (cell == null) return;
    final text = formatted ? cell.text : (cell.raw ?? cell.text);
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    _message(formatted ? 'Value copied.' : 'Stored value copied.');
  }

  void _message(String text) {
    showMessage(context, text);
  }

  List<String> get _notices => [
    ...?_workbook?.notices,
    if (_workbook case final workbook? when workbook.hiddenSheets > 0)
      workbook.hiddenSheets == 1
          ? '1 hidden sheet is not shown.'
          : '${workbook.hiddenSheets} hidden sheets are not shown.',
    ...?_sheet?.notices,
    if (_table case final table?)
      'Read as ${table.encoding}, separated by ${switch (table.delimiter) {
        '\t' => 'tabs',
        ',' => 'commas',
        ';' => 'semicolons',
        _ => '“${table.delimiter}”',
      }}. Values are shown exactly as written.',
  ];

  void _showDetails() {
    final format = documentFormatFor(extensionOf(widget.file.details.name));
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text(
              'About this preview',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text('Viewer: ${format?.viewer ?? 'PORTA spreadsheet grid'}'),
            Text(
              'Support: ${format?.tier.label ?? 'Preview with limitations'}',
            ),
            const SizedBox(height: 12),
            for (final notice in _notices)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('• $notice'),
              ),
            if (format != null)
              for (final limit in format.limits)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text('• $limit'),
                ),
            const SizedBox(height: 8),
            const Text('The original file is never changed.'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sheet = _sheet;
    return PopScope(
      // Back closes the search, not the document.
      canPop: !_finding,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _toggleFind();
      },
      child: Scaffold(
        appBar: ViewerAppBar(
          file: widget.file.details,
          format: _format,
          showInfo: false,
          actions: [
            PopupMenuButton<String>(
              tooltip: 'More options',
              onSelected: (value) => switch (value) {
                'in' => _grid.zoomBy(1.25),
                'out' => _grid.zoomBy(0.8),
                'reset' => _grid.resetZoom(),
                'raw' => _copy(formatted: false),
                'details' => _showDetails(),
                _ => unawaited(
                  showFileInformation(
                    context,
                    widget.file.details,
                    format: _format,
                  ),
                ),
              },
              itemBuilder: (context) => [
                if (sheet != null) ...const [
                  PopupMenuItem(value: 'in', child: Text('Zoom in')),
                  PopupMenuItem(value: 'out', child: Text('Zoom out')),
                  PopupMenuItem(value: 'reset', child: Text('Reset zoom')),
                  PopupMenuItem(value: 'raw', child: Text('Copy stored value')),
                  PopupMenuItem(
                    value: 'details',
                    child: Text('About this preview'),
                  ),
                ],
                const PopupMenuItem(
                  value: 'info',
                  child: Text('File information'),
                ),
              ],
            ),
          ],
        ),
        bottomNavigationBar: sheet == null ? null : _bottomBar(context),
        body: KeepAwake(
          enabled: DocumentScope.read(context)?.store.keepScreenOn ?? false,
          child: SafeArea(
            top: false,
            child: _error != null
                ? ViewerStatus.error(_error!)
                : _sheets.isEmpty
                ? const ViewerStatus.loading('Opening spreadsheet…')
                : Focus(
                    focusNode: _focus,
                    autofocus: true,
                    onKeyEvent: _key,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_notices.isNotEmpty) _noticeBar(context),
                        if (_finding) _findBar(context),
                        if (sheet != null) _cellBar(context, sheet),
                        Expanded(
                          child: _loadingSheet
                              ? const ViewerStatus.loading('Reading sheet…')
                              : _sheetError != null
                              ? ViewerStatus.error(_sheetError!)
                              : sheet == null
                              ? const SizedBox.shrink()
                              : Semantics(
                                  label:
                                      'Worksheet ${sheet.name}. ${_selectionLabel(sheet)}',
                                  child: SpreadsheetGrid(
                                    sheet: sheet,
                                    controller: _grid,
                                    selected: _selected,
                                    onSelect: (cell) {
                                      _focus.requestFocus();
                                      _select(cell, reveal: false);
                                    },
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  String _selectionLabel(Worksheet sheet) {
    final selected = _selected;
    if (selected == null) return 'No cell selected.';
    final cell = sheet.cell(selected.$1, selected.$2);
    final address = cellAddress(selected.$1, selected.$2);
    return cell == null || cell.text.isEmpty
        ? 'Selected cell $address is empty.'
        : 'Selected cell $address: ${cell.text}.';
  }

  Widget _noticeBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final notices = _notices;
    return Material(
      color: colors.surfaceContainerHigh,
      child: InkWell(
        onTap: _showDetails,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          child: Row(
            children: [
              Icon(
                Icons.info_outline,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  notices.length == 1
                      ? notices.single
                      : 'Preview — ${notices.first}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              TextButton(onPressed: _showDetails, child: const Text('Details')),
            ],
          ),
        ),
      ),
    );
  }

  Widget _findBar(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            autofocus: true,
            focusNode: _findFocus,
            maxLength: 120,
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'Find on this sheet',
              counterText: '',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: _search,
            onSubmitted: (_) => _step(1),
          ),
        ),
        Text(
          _query.trim().isEmpty
              ? ''
              : _matches.isEmpty
              ? 'No matches'
              : '${_match + 1} of ${_matches.length}',
        ),
        IconButton(
          tooltip: 'Previous match',
          onPressed: _matches.isEmpty ? null : () => _step(-1),
          icon: const Icon(Icons.keyboard_arrow_up),
        ),
        IconButton(
          tooltip: 'Next match',
          onPressed: _matches.isEmpty ? null : () => _step(1),
          icon: const Icon(Icons.keyboard_arrow_down),
        ),
        if (!widget.delimited)
          IconButton(
            tooltip: _formulas ? 'Search values only' : 'Also search formulas',
            isSelected: _formulas,
            onPressed: () {
              setState(() => _formulas = !_formulas);
              _search(_query);
            },
            icon: const Icon(Icons.functions),
          ),
      ],
    ),
  );

  Widget _cellBar(BuildContext context, Worksheet sheet) {
    final selected = _selected;
    final cell = selected == null ? null : sheet.cell(selected.$1, selected.$2);
    final theme = Theme.of(context);
    final formula = cell?.formula;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            TextButton(
              onPressed: _goTo,
              child: Text(
                selected == null ? '—' : cellAddress(selected.$1, selected.$2),
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    cell == null || cell.text.isEmpty
                        ? (formula == null ? 'Empty' : 'No saved result')
                        : cell.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (formula != null)
                    Text(
                      formula.startsWith('Shared formula')
                          ? '$formula · last saved result'
                          : '=$formula · last saved result',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    )
                  else if (cell?.raw case final raw?)
                    Text(
                      'Stored value: $raw',
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Copy value',
              onPressed: cell == null || cell.text.isEmpty
                  ? null
                  : () => _copy(formatted: true),
              icon: const Icon(Icons.copy, size: 20),
            ),
          ],
        ),
      ),
    );
  }

  /// The sheets to choose from, and the two things most often done on one.
  Widget _bottomBar(BuildContext context) => Material(
    elevation: 3,
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: SafeArea(
      top: false,
      child: Row(
        children: [
          Expanded(
            child: _sheets.length > 1
                ? _sheetTabs(context)
                : const SizedBox.shrink(),
          ),
          ReaderAction(
            icon: _finding ? Icons.search_off : Icons.search,
            label: 'Find',
            tooltip: _finding ? 'Close find' : 'Find in sheet',
            selected: _finding,
            onPressed: _toggleFind,
          ),
          ReaderAction(
            icon: Icons.my_location,
            label: 'Go to',
            tooltip: 'Go to cell',
            onPressed: _goTo,
          ),
        ],
      ),
    ),
  );

  void _toggleFind() {
    setState(() {
      _finding = !_finding;
      if (!_finding) _matches = const [];
    });
    if (_finding) {
      // Autofocus gives way to the grid, which holds the focus.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _finding) _findFocus.requestFocus();
      });
    }
  }

  Widget _sheetTabs(BuildContext context) => SizedBox(
    height: 48,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      itemCount: _sheets.length,
      separatorBuilder: (_, _) => const SizedBox(width: 6),
      itemBuilder: (context, index) {
        final entry = _sheets[index];
        return ChoiceChip(
          avatar: entry.chart ? const Icon(Icons.bar_chart, size: 16) : null,
          label: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(entry.name, overflow: TextOverflow.ellipsis),
          ),
          selected: index == _sheetIndex,
          onSelected: (_) {
            if (index != _sheetIndex) unawaited(_showSheet(index));
          },
        );
      },
    ),
  );
}
