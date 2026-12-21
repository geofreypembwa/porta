import 'package:material_ui/material_ui.dart';

import 'landing_page.dart';
import 'site_theme.dart';

void main() => runApp(const PortaSite());

/// The PORTA landing page: one quiet page, no sound, no trackers and nothing
/// loaded from other sites. It follows the visitor's light or dark setting.
class PortaSite extends StatefulWidget {
  const PortaSite({super.key});

  @override
  State<PortaSite> createState() => _PortaSiteState();
}

class _PortaSiteState extends State<PortaSite> {
  ThemeMode _mode = ThemeMode.system;

  void _toggle(Brightness current) => setState(
    () => _mode = current == Brightness.dark ? ThemeMode.light : ThemeMode.dark,
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'PORTA — Everything you keep, within reach',
    debugShowCheckedModeBanner: false,
    theme: siteTheme(Brightness.light),
    darkTheme: siteTheme(Brightness.dark),
    themeMode: _mode,
    home: LandingPage(onToggleTheme: _toggle),
  );
}
