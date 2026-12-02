import 'package:material_ui/material_ui.dart';

import '../shared/porta_brand.dart';
import '../shared/brisk_artwork.dart';
import 'porta_theme.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.onStart,
    this.storageUnavailable = false,
  });

  final VoidCallback onStart;
  final bool storageUnavailable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                      const SizedBox(height: 32),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          style: portaActionStyle,
                          onPressed: onStart,
                          child: const Text('Get started'),
                        ),
                      ),
                      if (storageUnavailable)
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
