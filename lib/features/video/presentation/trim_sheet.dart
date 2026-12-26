import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/messages.dart';
import '../../files/file_operations.dart';
import '../data/trim.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'video_common.dart';

/// Picks the part of [item] to keep and saves it as a new video.
Future<void> showTrimSheet(BuildContext context, VideoItem item) {
  final video = VideoScope.of(context);
  final length = item.duration!;
  var range = RangeValues(0, length.inMilliseconds / 1000);
  var saving = false;
  Duration at(double seconds) =>
      Duration(milliseconds: (seconds * 1000).round());
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setSheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Trim', style: Theme.of(sheet).textTheme.titleMedium),
              Text(
                '${videoTime(at(range.start))} to ${videoTime(at(range.end))}',
              ),
              RangeSlider(
                values: range,
                max: length.inMilliseconds / 1000,
                onChanged: saving
                    ? null
                    : (values) => setSheet(() => range = values),
              ),
              const Text(
                'A new file is saved beside the original, which is not '
                'changed. Without re-encoding, the cut starts at the nearest '
                'earlier key frame, which can be a few seconds before.',
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: saving || range.end - range.start < 1
                    ? null
                    : () async {
                        setSheet(() => saving = true);
                        String said;
                        try {
                          final saved = await saveTrim(
                            video.platform,
                            item.reference,
                            at(range.start),
                            at(range.end),
                          );
                          said = saved == null
                              ? 'PORTA can’t cut this format.'
                              : 'Saved ${saved.pathSegments.last}';
                          unawaited(video.loadedLibrary?.refresh());
                        } on FileOperationException catch (error) {
                          said = error.failure.message;
                        }
                        if (!context.mounted) return;
                        if (sheet.mounted) Navigator.pop(sheet);
                        showMessage(context, said);
                      },
                child: Text(saving ? 'Saving…' : 'Save as a new video'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
