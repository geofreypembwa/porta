import 'package:material_ui/material_ui.dart';

import '../../shared/messages.dart';
import '../../shared/strings.dart';
import '../library/local_library.dart';
import '../../app/porta_theme.dart';

String themeName(AppLocalizations strings, ThemeMode mode) => switch (mode) {
  ThemeMode.system => strings.themeSystem,
  ThemeMode.light => strings.themeLight,
  ThemeMode.dark => strings.themeDark,
};

/// Settings → Appearance: light or dark, a black background for dark, and the
/// accent colour. Each choice shows at once.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key, required this.library});

  final LocalLibrary library;

  Future<void> _save(BuildContext context, Future<void> change) async {
    try {
      await change;
    } on Exception {
      if (context.mounted) {
        showMessage(context, 'Couldn’t save this setting. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Appearance')),
    body: ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        final look = library.look;
        final brightness = Theme.of(context).brightness;
        return ListView(
          padding: EdgeInsets.only(
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            RadioGroup<ThemeMode>(
              groupValue: library.mode,
              onChanged: (mode) {
                if (mode != null) _save(context, library.changeTheme(mode));
              },
              child: Column(
                children: [
                  for (final mode in ThemeMode.values)
                    RadioListTile<ThemeMode>(
                      value: mode,
                      title: Text(themeName(context.strings, mode)),
                    ),
                ],
              ),
            ),
            SwitchListTile(
              title: const Text('Black background'),
              subtitle: const Text('In the dark theme.'),
              value: look.black,
              onChanged: (value) => _save(context, library.changeBlack(value)),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                'Accent colour',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final accent in PortaAccent.values)
                    ChoiceChip(
                      key: ValueKey('accent-${accent.name}'),
                      avatar: CircleAvatar(
                        backgroundColor: accent.of(brightness),
                      ),
                      showCheckmark: false,
                      label: Text(accent.label),
                      selected: accent == look.accent,
                      onSelected: (_) =>
                          _save(context, library.changeAccent(accent)),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}
