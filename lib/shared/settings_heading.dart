import 'package:material_ui/material_ui.dart';

/// The heading over a group of settings, the same on every settings screen.
/// The pages for a kind of file use the same ones in the same order: Playing,
/// Viewing or Reading, then Display, Library and History.
class SettingsHeading extends StatelessWidget {
  const SettingsHeading(this.text, {super.key, this.minor = false});

  final String text;

  /// A smaller heading, for a group inside one of the main ones.
  final bool minor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, minor ? 12 : 20, 16, 4),
      child: Semantics(
        header: true,
        child: Text(text, style: minor ? theme.titleSmall : theme.titleMedium),
      ),
    );
  }
}
