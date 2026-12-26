import 'package:material_ui/material_ui.dart';

/// The thin line that says a list is being looked over. Its room is there
/// whether or not it shows, so the list never jumps when a look begins or ends.
class BusyLine extends StatelessWidget {
  const BusyLine({super.key, required this.busy});

  final bool busy;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 2,
    child: busy ? const LinearProgressIndicator(minHeight: 2) : null,
  );
}
