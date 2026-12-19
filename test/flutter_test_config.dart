import 'dart:async';

import 'package:porta/features/audio/presentation/marquee_text.dart';

/// A long title scrolls for as long as it is on screen, which would keep
/// `pumpAndSettle` from ever settling. The scrolling is switched off for every
/// test and the marquee's own tests turn it back on.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  MarqueeText.enabled = false;
  await testMain();
}
