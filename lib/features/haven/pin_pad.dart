import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import 'haven_lock.dart';

/// PORTA's own number pad, so no keyboard app sees the PIN.
///
/// The digits are shown as dots and never spoken or logged.
class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.title,
    required this.onSubmit,
    this.message,
    this.problem = false,
    this.enabled = true,
    this.action = 'Continue',
    this.onFingerprint,
    this.footer,
  });

  final String title;

  /// Under the title: a hint, or what went wrong.
  final String? message;
  final bool problem;
  final bool enabled;
  final String action;

  /// Called with the PIN. The dots are cleared afterwards.
  final Future<void> Function(String pin) onSubmit;
  final VoidCallback? onFingerprint;
  final Widget? footer;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String _pin = '';
  bool _busy = false;

  bool get _live => widget.enabled && !_busy;

  void _add(String digit) {
    if (!_live || _pin.length >= HavenLock.maxPin) return;
    HapticFeedback.selectionClick();
    setState(() => _pin += digit);
  }

  void _erase() {
    if (_pin.isEmpty || !_live) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submit() async {
    if (!_live || _pin.length < HavenLock.minPin) return;
    final pin = _pin;
    setState(() => _busy = true);
    try {
      await widget.onSubmit(pin);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _pin = '';
        });
      }
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final digit = event.character;
    if (digit != null && RegExp(r'^[0-9]$').hasMatch(digit)) {
      _add(digit);
    } else if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _erase();
    } else if (event.logicalKey == LogicalKeyboardKey.enter) {
      _submit();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final theme = Theme.of(context);
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.lock_outline, size: 32, color: palette.accent),
        const SizedBox(height: 12),
        Text(
          widget.title,
          style: theme.textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          child: Text(
            widget.message ?? '',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: widget.problem ? theme.colorScheme.error : palette.muted,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Semantics(
          label: '${_pin.length} digits entered',
          child: SizedBox(
            height: 16,
            child: _busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < _pin.length; i++)
                        Container(
                          width: 12,
                          height: 12,
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: palette.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
    final pad = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final row in ['123', '456', '789'])
            Row(children: [for (final digit in row.split('')) _digit(digit)]),
          Row(
            children: [
              Expanded(
                child: widget.onFingerprint == null
                    ? const SizedBox(height: 60)
                    : IconButton(
                        tooltip: 'Use fingerprint',
                        iconSize: 28,
                        constraints: const BoxConstraints(minHeight: 60),
                        onPressed: _busy ? null : widget.onFingerprint,
                        icon: const Icon(Icons.fingerprint),
                      ),
              ),
              _digit('0'),
              Expanded(
                child: IconButton(
                  tooltip: 'Delete digit',
                  constraints: const BoxConstraints(minHeight: 60),
                  onPressed: _live && _pin.isNotEmpty ? _erase : null,
                  icon: const Icon(Icons.backspace_outlined),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _live && _pin.length >= HavenLock.minPin
                  ? _submit
                  : null,
              child: Text(widget.action),
            ),
          ),
          ?widget.footer,
        ],
      ),
    );
    return Focus(
      autofocus: true,
      onKeyEvent: _key,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth > box.maxHeight && box.maxWidth >= 560;
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: wide
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(child: words),
                        const SizedBox(width: 48),
                        Flexible(child: pad),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [words, const SizedBox(height: 24), pad],
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _digit(String digit) => Expanded(
    child: TextButton(
      style: TextButton.styleFrom(minimumSize: const Size(0, 60)),
      onPressed: _live ? () => _add(digit) : null,
      child: Text(digit, style: Theme.of(context).textTheme.headlineSmall),
    ),
  );
}
