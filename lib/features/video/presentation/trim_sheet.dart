import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../shared/messages.dart';
import '../../files/file_operations.dart';
import '../data/trim.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'video_common.dart';

/// Picks the part of [item] to keep and saves it as a new video.
Future<void> showTrimSheet(BuildContext context, VideoItem item) {
  final platform = VideoScope.of(context).platform;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _TrimSheet(item: item, host: context),
  ).whenComplete(() => unawaited(platform.releasePreview()));
}

class _TrimSheet extends StatefulWidget {
  const _TrimSheet({required this.item, required this.host});

  final VideoItem item;

  /// The screen under the sheet, which outlives it.
  final BuildContext host;

  @override
  State<_TrimSheet> createState() => _TrimSheetState();
}

class _TrimSheetState extends State<_TrimSheet> {
  late final _length = widget.item.duration!;
  late var _range = RangeValues(0, _length.inMilliseconds / 1000);
  var _saving = false;

  /// Where the new video will begin, and the pictures at both ends.
  Duration? _from;
  Uint8List? _first;
  Uint8List? _last;
  var _asked = 0;

  Duration _at(double seconds) =>
      Duration(milliseconds: (seconds * 1000).round());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_look()));
  }

  Future<void> _look() async {
    if (!mounted) return;
    final asked = ++_asked;
    final platform = VideoScope.of(context).platform;
    final reference = widget.item.reference;
    final start = _at(_range.start);
    final from = await platform.cutStart(reference, start);
    final first = await platform.previewFrame(reference, from ?? start);
    final last = await platform.previewFrame(reference, _at(_range.end));
    // The handles may have moved on meanwhile.
    if (!mounted || asked != _asked) return;
    setState(() {
      _from = from;
      _first = first;
      _last = last;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final video = VideoScope.of(context);
    String said;
    try {
      final saved = await saveTrim(
        video.platform,
        widget.item.reference,
        _at(_range.start),
        _at(_range.end),
      );
      said = saved == null
          ? 'PORTA can’t cut this format.'
          : 'Saved ${saved.pathSegments.last}';
      unawaited(video.loadedLibrary?.refresh());
    } on FileOperationException catch (error) {
      said = error.failure.message;
    }
    if (mounted) Navigator.pop(context);
    if (widget.host.mounted) showMessage(widget.host, said);
  }

  Widget _frame(Uint8List? picture, String label) => Expanded(
    child: Column(
      children: [
        SizedBox(
          height: 90,
          child: picture == null
              ? const Icon(Icons.movie_outlined)
              : Image.memory(picture, gaplessPlayback: true),
        ),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    // A second or more before the chosen point is worth saying.
    final early = switch (_from) {
      final from? when _at(_range.start) - from >= const Duration(seconds: 1) =>
        from,
      _ => null,
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Trim', style: Theme.of(context).textTheme.titleMedium),
            Text(
              '${videoTime(_at(_range.start))} to '
              '${videoTime(_at(_range.end))}',
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _frame(_first, 'First picture'),
                const SizedBox(width: 8),
                _frame(_last, 'Last picture'),
              ],
            ),
            RangeSlider(
              values: _range,
              max: _length.inMilliseconds / 1000,
              onChanged: _saving
                  ? null
                  : (values) => setState(() => _range = values),
              onChangeEnd: (_) => unawaited(_look()),
            ),
            Text(
              early == null
                  ? 'A new file is saved beside the original, which is not '
                        'changed.'
                  : 'This video can only be cut at certain points, so the new '
                        'file will start at ${videoTime(early)}. The original '
                        'is not changed.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _saving || _range.end - _range.start < 1
                  ? null
                  : () => unawaited(_save()),
              child: Text(_saving ? 'Saving…' : 'Save as a new video'),
            ),
          ],
        ),
      ),
    );
  }
}
