import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bin/bin.dart';
import '../bin/bin_screen.dart';

/// Said after deleting: the bin is on the same storage, so nothing is freed
/// yet.
class BinNote extends StatelessWidget {
  const BinNote(this.bin, {super.key});

  final Bin bin;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.info_outline),
    title: const Text('Files in the bin still take space until it is emptied.'),
    trailing: TextButton(
      onPressed: () => unawaited(openBin(context, bin)),
      child: const Text('Open bin'),
    ),
  );
}
