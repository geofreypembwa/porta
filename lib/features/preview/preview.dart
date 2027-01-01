import 'dart:async';

import '../../shared/porta_motion.dart';

import 'package:material_ui/material_ui.dart';

import 'preview_card.dart';

/// Looking inside a file without opening it.
///
/// Looking is not opening: a preview never changes Recent, Continue, reading
/// positions, watched state, play counts or the music queue. It reads only,
/// writes nothing to disk, stays offline and stops when the card closes.

/// One file the card can show.
class PreviewEntry {
  const PreviewEntry({
    required this.name,
    required this.icon,
    required this.source,
    required this.open,
    this.bytes,
    this.modified,
    this.select,
    this.menu,
  });

  final String name;
  final IconData icon;
  final int? bytes;
  final DateTime? modified;

  /// Made when the card turns to this file, and disposed when it leaves it.
  final PreviewSource Function() source;
  final VoidCallback open;

  /// Starts selecting with this file, where its list can select.
  final VoidCallback? select;

  /// The file's usual menu.
  final VoidCallback? menu;
}

/// Why a file has no preview, in words for the card.
class PreviewUnavailable implements Exception {
  const PreviewUnavailable(this.reason);

  final String reason;
}

/// What one kind of file shows: how many places the line steps through, what
/// each is called, and its picture.
abstract class PreviewSource {
  /// Throws [PreviewUnavailable] when there is nothing to show.
  Future<void> load() async {}

  /// One means there is no line.
  int get steps => 1;

  String label(int step) => '';

  Widget build(BuildContext context, int step);

  /// Left and right on a source that keeps its own line.
  void nudge(int by) {}

  void dispose() {}

  /// Called once the whole card has closed, for each source it showed.
  void closed() {}
}

/// A file with details only.
class NoPreview extends PreviewSource {
  NoPreview([this.reason = 'No preview for this kind of file.']);

  final String reason;

  @override
  Future<void> load() => Future.error(PreviewUnavailable(reason));

  @override
  Widget build(BuildContext context, int step) => const SizedBox.shrink();
}

/// Shows the file at [index] of [count] in a card over the list. The card
/// moves to the files beside it with the arrow keys.
Future<void> showFilePreview(
  BuildContext context, {
  required int count,
  required int index,
  required PreviewEntry Function(int index) entry,
}) {
  // A search field would get the focus back when the card closes, and the
  // keyboard would cover the list again. A row that has it keeps it, so the
  // arrow keys carry on from there.
  final focused = FocusManager.instance.primaryFocus;
  if (focused?.context?.findAncestorStateOfType<EditableTextState>() != null) {
    focused!.unfocus();
  }
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close preview',
    barrierColor: Colors.black54,
    transitionDuration: PortaMotion.of(context, PortaMotion.quick),
    pageBuilder: (_, _, _) =>
        PreviewCard(count: count, index: index, entry: entry),
    transitionBuilder: (_, animation, _, child) => FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: Tween(
          begin: 0.94,
          end: 1.0,
        ).animate(CurvedAnimation(parent: animation, curve: PortaMotion.enter)),
        child: child,
      ),
    ),
  );
}
