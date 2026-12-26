import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/file_labels.dart';
import 'preview.dart';

/// The card a preview is shown in: name and details, the content, a labelled
/// line, then Open, Select and the file's menu.
class PreviewCard extends StatefulWidget {
  const PreviewCard({
    super.key,
    required this.count,
    required this.index,
    required this.entry,
  });

  final int count;
  final int index;
  final PreviewEntry Function(int index) entry;

  @override
  State<PreviewCard> createState() => _PreviewCardState();
}

class _PreviewCardState extends State<PreviewCard> {
  late int _index = widget.index;
  late PreviewEntry _entry;
  late PreviewSource _source;
  int _step = 0;
  bool _ready = false;
  String? _reason;

  @override
  void initState() {
    super.initState();
    _show();
  }

  final _shown = <PreviewSource>[];

  void _show() {
    final entry = _entry = widget.entry(_index);
    final source = _source = entry.source();
    _shown.add(source);
    _step = 0;
    _ready = false;
    _reason = null;
    unawaited(_load(source));
  }

  Future<void> _load(PreviewSource source) async {
    String? reason;
    try {
      await source.load();
    } on PreviewUnavailable catch (error) {
      reason = error.reason;
    } on Object {
      reason = 'This file could not be previewed.';
    }
    // The card may have moved on or closed while the file was read.
    if (!mounted || source != _source) return;
    setState(() {
      _ready = reason == null;
      _reason = reason;
    });
  }

  @override
  void dispose() {
    _source.dispose();
    for (final source in _shown) {
      source.closed();
    }
    super.dispose();
  }

  void _move(int by) {
    final next = _index + by;
    if (next < 0 || next >= widget.count) return;
    final old = _source;
    setState(() {
      _index = next;
      _show();
    });
    old.dispose();
  }

  void _seek(int step) {
    if (!_ready) return;
    final next = step.clamp(0, _source.steps - 1);
    if (next != _step) setState(() => _step = next);
  }

  void _arrow(int by) {
    if (!_ready) return;
    _source.steps > 1 ? _seek(_step + by) : _source.nudge(by);
  }

  void _close() => Navigator.of(context).pop();

  /// Closes the card first: what follows belongs to the list behind it.
  void _then(VoidCallback action) {
    _close();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = _entry;
    final date = entry.modified;
    final details = [
      if (sizeLabel(entry.bytes) case final size when size.isNotEmpty) size,
      if (date != null)
        MaterialLocalizations.of(context).formatMediumDate(date),
    ].join(' · ');
    final line = _ready && _source.steps > 1;
    final size = MediaQuery.sizeOf(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): _close,
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _arrow(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _arrow(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
      },
      child: Focus(
        autofocus: true,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 640,
                maxHeight: size.height * 0.86,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Material(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      // The top of the card is pulled down to close it.
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragEnd: (drag) {
                          if ((drag.primaryVelocity ?? 0) > 300) _close();
                        },
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                          child: Row(
                            children: [
                              Icon(entry.icon),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium,
                                    ),
                                    if (details.isNotEmpty)
                                      Text(
                                        details,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(child: _content(theme)),
                      if (line) ...[
                        Slider(
                          value: _step.toDouble(),
                          max: (_source.steps - 1).toDouble(),
                          divisions: _source.steps - 1 <= 100
                              ? _source.steps - 1
                              : null,
                          semanticFormatterCallback: (value) =>
                              _source.label(value.round()),
                          onChanged: (value) => _seek(value.round()),
                        ),
                        Text(
                          _source.label(_step),
                          style: theme.textTheme.labelLarge,
                        ),
                      ],
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 8, 8),
                        child: Row(
                          children: [
                            FilledButton(
                              onPressed: () => _then(entry.open),
                              child: const Text('Open'),
                            ),
                            const SizedBox(width: 8),
                            if (entry.select case final select?)
                              TextButton(
                                onPressed: () => _then(select),
                                child: const Text('Select'),
                              ),
                            const Spacer(),
                            if (entry.menu case final menu?)
                              IconButton(
                                tooltip: 'More actions',
                                icon: const Icon(Icons.more_vert),
                                onPressed: () => _then(menu),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(ThemeData theme) {
    if (_reason case final reason?) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_entry.icon, size: 64),
              const SizedBox(height: 12),
              Text(reason, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
    }
    if (!_ready) return const Center(child: CircularProgressIndicator());
    return ColoredBox(
      color: theme.colorScheme.surfaceContainerHighest,
      child: SizedBox.expand(child: _source.build(context, _step)),
    );
  }
}
