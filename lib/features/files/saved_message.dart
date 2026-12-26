import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../shared/messages.dart';
import 'file_access.dart';
import 'file_details.dart';
import 'file_router.dart';
import 'viewer_for.dart';

/// Says that a new file was saved, with a button that opens it. Take
/// [messenger] and [navigator] before any waiting, as the screen that saved
/// the file may be gone by then.
void sayOpenable(
  ScaffoldMessengerState? messenger,
  NavigatorState? navigator,
  String message,
  Uri? saved,
) {
  if (messenger == null) return;
  if (saved == null || !saved.isScheme('file') || navigator == null) {
    messenger.say(message);
    return;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 8),
        // With a button, Flutter would otherwise keep it on screen.
        persist: false,
        action: SnackBarAction(
          label: 'Open',
          onPressed: () => unawaited(_open(messenger, navigator, saved)),
        ),
      ),
    );
}

Future<void> _open(
  ScaffoldMessengerState messenger,
  NavigatorState navigator,
  Uri saved,
) async {
  final path = saved.toFilePath();
  Widget? viewer;
  try {
    final selected = SelectedFile(
      details: FileDetails(
        name: saved.pathSegments.last,
        byteLength: await File(path).length(),
      ),
      access: LocalFileAccess(path),
      reference: saved,
    );
    viewer = viewerFor(await routeFile(selected), selected, () async => null);
  } on Object {
    viewer = null;
  }
  if (!navigator.mounted) return;
  if (viewer == null) {
    messenger.say('PORTA could not open that file.');
    return;
  }
  final screen = viewer;
  await navigator.push(MaterialPageRoute<void>(builder: (_) => screen));
}
