import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/file_labels.dart';
import '../../../shared/messages.dart';
import '../app_updater.dart';

/// A newer release that PORTA can fetch and install: what it costs to
/// download, how far it is, and the button for the next step.
class UpdateTile extends StatelessWidget {
  const UpdateTile({
    super.key,
    required this.updater,
    required this.plan,
    required this.current,
    this.notes,
  });

  final AppUpdater updater;
  final UpdatePlan plan;
  final String current;

  /// The first line of the release notes.
  final String? notes;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      final theme = Theme.of(context);
      // What happened to another version says nothing about this one.
      final stage = updater.plan?.version.compareTo(plan.version) == 0
          ? updater.stage
          : UpdateStage.idle;
      return Padding(
        key: const Key('update-tile'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'PORTA ${plan.version} is available',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${plan.patch == null ? 'Download' : 'Small update'}: '
              '${sizeLabel(plan.downloadSize)}. You have $current. Your '
              'playlists, favorites and settings stay.'
              '${notes == null ? '' : '\n$notes'}',
            ),
            const SizedBox(height: 8),
            ...switch (stage) {
              UpdateStage.idle => [
                FilledButton.icon(
                  key: const Key('update-download'),
                  onPressed: updater.busy
                      ? null
                      : () => unawaited(updater.download(plan)),
                  icon: const Icon(Icons.download),
                  label: const Text('Download update'),
                ),
              ],
              UpdateStage.downloading => [
                LinearProgressIndicator(value: updater.progress),
                const SizedBox(height: 4),
                Text('Downloading… ${(updater.progress * 100).floor()}%'),
              ],
              UpdateStage.preparing => [
                const LinearProgressIndicator(),
                const SizedBox(height: 4),
                const Text('Checking the download…'),
              ],
              UpdateStage.ready => [
                FilledButton.icon(
                  key: const Key('update-install'),
                  onPressed: () => unawaited(_install(context)),
                  icon: const Icon(Icons.system_update),
                  label: const Text('Install'),
                ),
                const SizedBox(height: 4),
                const Text('Android asks you before anything is installed.'),
              ],
              UpdateStage.failed => [
                Text(
                  updater.problem ?? '',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (updater.offerWhole)
                      FilledButton(
                        key: const Key('update-whole'),
                        onPressed: () => unawaited(
                          updater.download(plan, whole: true),
                        ),
                        child: Text(
                          'Download the whole app '
                          '(${sizeLabel(plan.whole.size)})',
                        ),
                      ),
                    OutlinedButton(
                      key: const Key('update-retry'),
                      onPressed: () => unawaited(updater.download(plan)),
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ],
            },
          ],
        ),
      );
    },
  );

  Future<void> _install(BuildContext context) async {
    try {
      if (await updater.install() || !context.mounted) return;
      final open = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Allow PORTA to install updates'),
          content: const Text(
            'Android asks for this once. On the next screen turn on “Allow '
            'from this source”, come back and tap Install again.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Open Android settings'),
            ),
          ],
        ),
      );
      if (open == true) await updater.installer.openInstallSettings();
    } on PlatformException {
      if (context.mounted) {
        showMessage(context, 'Android could not open the installer.');
      }
    }
  }
}
