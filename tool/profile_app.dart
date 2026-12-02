import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';

/// Instrumented entry point for local profile builds. It emits only timings.
void main() {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final startup = Stopwatch()..start();
  binding.addPostFrameCallback((_) {
    debugPrint(
      'PORTA PROFILE dart_first_frame_us=${startup.elapsedMicroseconds}',
    );
  });
  binding.addTimingsCallback((frames) {
    for (final frame in frames) {
      debugPrint(
        'PORTA PROFILE frame_us build=${frame.buildDuration.inMicroseconds} '
        'raster=${frame.rasterDuration.inMicroseconds} '
        'total=${frame.totalSpan.inMicroseconds}',
      );
    }
  });
  runApp(const PortaApp());
}
