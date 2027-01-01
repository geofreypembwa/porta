import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/file_labels.dart';
import '../../../shared/messages.dart';
import '../app_updater.dart';

/// A newer release that PORTA can fetch and install: what it costs to
/// download, how far it is, and the button for the next step.
class UpdateTile extends StatefulWidget {
  const UpdateTile({
    super.key,
    required this.updater,
    required this.plan,
    required this.current,
    this.notes,
    this.retryDelay,
  });

  final AppUpdater updater;
  final UpdatePlan plan;
  final String current;

  /// The first line of the release notes.
  final String? notes;

  /// How long to wait before retrying [UpdateInstaller.canInstall] when it
  /// is still false right after returning from Android settings. Falls back
  /// to [AppUpdater.retryDelay] when unset.
  final Duration? retryDelay;

  @override
  State<UpdateTile> createState() => _UpdateTileState();
}

class _UpdateTileState extends State<UpdateTile> {
  late final AppLifecycleListener _lifecycle;
  bool _awaitingSettings = false;
  bool _metered = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        unawaited(_readNetwork());
        unawaited(_returnedFromSettings());
      },
    );
    unawaited(_readNetwork());
  }

  Future<void> _readNetwork() async {
    final metered = await widget.updater.installer.onMeteredNetwork();
    if (mounted && metered != _metered) setState(() => _metered = metered);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// After the person allows installs in Android settings, the installer
  /// opens by itself when they come back. Android may report the new
  /// permission a little late, so [UpdateInstaller.canInstall] is retried
  /// once after a short delay.
  Future<void> _returnedFromSettings() async {
    if (!_awaitingSettings) return;
    _awaitingSettings = false;
    final delay = widget.retryDelay ?? widget.updater.retryDelay;
    try {
      var allowed = await widget.updater.installer.canInstall();
      if (!allowed) {
        await Future<void>.delayed(delay);
        if (!mounted) return;
        allowed = await widget.updater.installer.canInstall();
      }
      if (!allowed) return;
      await widget.updater.install();
    } on PlatformException {
      if (mounted) {
        showMessage(context, 'Android could not open the installer.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.updater,
    builder: (context, _) {
      final theme = Theme.of(context);
      final updater = widget.updater;
      final plan = widget.plan;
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
              '${sizeLabel(plan.downloadSize)}. You have ${widget.current}. '
              'Your playlists, favorites and settings stay.'
              '${widget.notes == null ? '' : '\n${widget.notes}'}',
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
                if (_metered) ..._mobileData,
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
                        onPressed: () =>
                            unawaited(updater.download(plan, whole: true)),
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
                if (_metered) ..._mobileData,
              ],
            },
          ],
        ),
      );
    },
  );

  static const _mobileData = [
    SizedBox(height: 4),
    Text('This uses mobile data.'),
  ];

  Future<void> _install(BuildContext context) async {
    final updater = widget.updater;
    try {
      if (await updater.install() || !context.mounted) return;
      final open = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Allow PORTA to install updates'),
          content: const Text(
            'Turn on “Allow from this source” on the next screen, then '
            'come back.',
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
      if (open == true) {
        _awaitingSettings = true;
        await updater.installer.openInstallSettings();
      }
    } on PlatformException {
      _awaitingSettings = false;
      if (context.mounted) {
        showMessage(context, 'Android could not open the installer.');
      }
    }
  }
}
