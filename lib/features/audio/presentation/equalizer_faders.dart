import 'package:material_ui/material_ui.dart';

import '../domain/equalizer.dart';

/// Ten slim vertical faders spread across the full width, with the gain
/// numeric above and short frequency label below, matching the reference EQ.
class EqualizerBands extends StatelessWidget {
  const EqualizerBands({
    super.key,
    required this.effects,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final AudioEffects effects;
  final void Function(int band, double value) onChanged;
  final void Function(int band, double value) onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final gains = effects.gains;
    return Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < equalizerBands.length; i++)
              Expanded(
                child: Center(
                  child: Text(
                    gains[i] == 0 ? '0' : gains[i].toStringAsFixed(1),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: gains[i] == 0
                          ? colors.onSurfaceVariant
                          : colors.primary,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: Align(
                  alignment: Alignment.center,
                  child: Container(
                    height: 1,
                    color: colors.onSurface.withValues(alpha: 0.10),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < equalizerBands.length; i++)
                    Expanded(
                      child: _EqBandFader(
                        label: bandLabel(equalizerBands[i]),
                        value: gains[i],
                        enabled: true,
                        onChanged: (value) => onChanged(i, value),
                        onChangeEnd: (value) => onChangeEnd(i, value),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final hertz in equalizerBands)
              Expanded(
                child: Center(
                  child: Text(
                    _shortBandLabel(hertz),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

String _shortBandLabel(int hertz) =>
    hertz >= 1000 ? '${hertz ~/ 1000}K' : '$hertz';

class _EqBandFader extends StatefulWidget {
  const _EqBandFader({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  State<_EqBandFader> createState() => _EqBandFaderState();
}

class _EqBandFaderState extends State<_EqBandFader> {
  double? _dragValue;

  void _update(Offset local, Size size) {
    if (!widget.enabled || size.height <= 0) return;
    final fraction = (1 - local.dy / size.height).clamp(0.0, 1.0);
    final raw = -maxBandGain + fraction * maxBandGain * 2;
    final snapped = (raw * 2).round() / 2;
    final next = snapped.clamp(-maxBandGain, maxBandGain).toDouble();
    _dragValue = next;
    widget.onChanged(next);
  }

  void _end() {
    final value = _dragValue ?? widget.value;
    _dragValue = null;
    widget.onChangeEnd(value);
  }

  void _nudge(double delta) {
    if (!widget.enabled) return;
    final next = (widget.value + delta)
        .clamp(-maxBandGain, maxBandGain)
        .toDouble();
    widget.onChanged(next);
    widget.onChangeEnd(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      slider: true,
      enabled: widget.enabled,
      label: '${widget.label} band',
      value: '${widget.value.toStringAsFixed(1)} decibels',
      increasedValue: widget.enabled
          ? '${(widget.value + 1).clamp(-maxBandGain, maxBandGain).toStringAsFixed(1)} decibels'
          : null,
      decreasedValue: widget.enabled
          ? '${(widget.value - 1).clamp(-maxBandGain, maxBandGain).toStringAsFixed(1)} decibels'
          : null,
      onIncrease: widget.enabled ? () => _nudge(1) : null,
      onDecrease: widget.enabled ? () => _nudge(-1) : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.enabled
                ? (details) => _update(details.localPosition, size)
                : null,
            onTapUp: widget.enabled ? (_) => _end() : null,
            onTapCancel: widget.enabled ? () => _dragValue = null : null,
            onVerticalDragStart: widget.enabled
                ? (details) => _update(details.localPosition, size)
                : null,
            onVerticalDragUpdate: widget.enabled
                ? (details) => _update(details.localPosition, size)
                : null,
            onVerticalDragEnd: widget.enabled ? (_) => _end() : null,
            child: CustomPaint(
              size: Size.infinite,
              painter: _BandFaderPainter(
                value: widget.value,
                enabled: widget.enabled,
                trackColor: colors.onSurface.withValues(alpha: 0.16),
                knobColor: widget.enabled
                    ? colors.onSurface
                    : colors.onSurface.withValues(alpha: 0.32),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BandFaderPainter extends CustomPainter {
  const _BandFaderPainter({
    required this.value,
    required this.enabled,
    required this.trackColor,
    required this.knobColor,
  });

  final double value;
  final bool enabled;
  final Color trackColor;
  final Color knobColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    const inset = 5.0;
    final track = Paint()
      ..color = trackColor
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cx, inset), Offset(cx, size.height - inset), track);
    final fraction = ((value + maxBandGain) / (maxBandGain * 2)).clamp(
      0.0,
      1.0,
    );
    final y = inset + (1 - fraction) * (size.height - inset * 2);
    canvas.drawCircle(
      Offset(cx, y),
      enabled ? 4.5 : 4,
      Paint()..color = knobColor,
    );
  }

  @override
  bool shouldRepaint(_BandFaderPainter old) =>
      old.value != value ||
      old.enabled != enabled ||
      old.trackColor != trackColor ||
      old.knobColor != knobColor;
}
