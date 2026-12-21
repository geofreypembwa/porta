import 'package:material_ui/material_ui.dart';

import '../shared/porta_brand.dart';
import '../shared/brisk_artwork.dart';
import 'porta_theme.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({
    super.key,
    required this.onStart,
    this.storageUnavailable = false,
  });

  /// Called with the answer to "Allow online features", which starts off.
  final void Function(bool allowOnline) onStart;
  final bool storageUnavailable;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  bool _online = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final widget = this.widget;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 48).clamp(
                  0,
                  double.infinity,
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    children: [
                      BriskArtPanel(
                        artwork: BriskArtwork.gateway,
                        emphasis: true,
                        child: Theme(
                          data: portaTheme(Brightness.dark),
                          child: const SizedBox(
                            width: double.infinity,
                            child: Center(
                              child: PortaBrand(stacked: true, size: 80),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 34),
                      Text(
                        'Welcome to PORTA',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        portaTagline,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Read, watch and listen to files already on this device.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 24),
                      SwitchListTile(
                        key: const Key('welcome-online'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Allow online features'),
                        subtitle: const Text(
                          'Update checks and lyrics lookups when you ask; cover art later. Off by default. You can change this any time in Settings.',
                        ),
                        value: _online,
                        onChanged: (value) => setState(() => _online = value),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          style: portaActionStyle,
                          onPressed: () => widget.onStart(_online),
                          child: const Text('Get started'),
                        ),
                      ),
                      if (widget.storageUnavailable)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              'Couldn’t save your setup. Try again.',
                              style: TextStyle(color: theme.colorScheme.error),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      const SizedBox(height: 18),
                      const Text(
                        'Your files stay on your device.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
