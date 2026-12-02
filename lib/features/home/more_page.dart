import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';

class MoreEntry {
  const MoreEntry(this.label, this.subtitle, this.icon, this.onTap);

  final String label;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
}

/// The More tab on phones: everything the bottom bar has no room for.
class MorePage extends StatelessWidget {
  const MorePage({super.key, required this.sections});

  final List<(String, List<MoreEntry>)> sections;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('More', style: Theme.of(context).textTheme.headlineMedium),
        for (final (title, entries) in sections) ...[
          Padding(
            padding: const EdgeInsets.only(top: 22, bottom: 8),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: palette.muted),
              ),
            ),
          ),
          PortaCard(
            child: Column(
              children: [
                for (var i = 0; i < entries.length; i++) ...[
                  if (i > 0) const Divider(height: 1, indent: 56),
                  ListTile(
                    leading: Icon(entries[i].icon, color: palette.accent),
                    title: Text(entries[i].label),
                    subtitle: Text(entries[i].subtitle),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: entries[i].onTap,
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}
