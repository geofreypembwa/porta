import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../online_feature.dart';
import '../online_services.dart';
import '../online_store.dart';
import '../../../shared/messages.dart';
import '../../video/presentation/find_details.dart';
import '../../video/video_services.dart';
import '../../../shared/file_labels.dart';
import '../../updates/presentation/update_controls.dart';

/// Settings → Online features: the master switch, one switch per feature, a
/// button to check for updates now, and the list of what PORTA sent.
class OnlineSettingsScreen extends StatefulWidget {
  const OnlineSettingsScreen({super.key});

  @override
  State<OnlineSettingsScreen> createState() => _OnlineSettingsScreenState();
}

class _OnlineSettingsScreenState extends State<OnlineSettingsScreen> {
  Future<void> _save(Future<void> operation) async {
    try {
      await operation;
    } on Exception {
      if (mounted) {
        showMessage(context, 'Couldn’t save this setting. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final online = OnlineScope.of(context);
    final store = online.store;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Online features')),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            const ListTile(
              leading: Icon(Icons.shield_outlined),
              title: Text('Off until you turn it on'),
              subtitle: Text(
                'Each switch says what it sends. File paths and device details '
                'are never sent.',
              ),
            ),
            SwitchListTile(
              key: const Key('online-master'),
              secondary: const Icon(Icons.public),
              title: const Text('Allow online features'),
              subtitle: Text(
                store.enabled
                    ? 'On. Each feature also has its own switch.'
                    : 'Off. PORTA makes no network requests.',
              ),
              value: store.enabled,
              onChanged: (value) => _save(store.setEnabled(value)),
            ),
            for (final feature in OnlineFeature.values.where((f) => f.built))
              if (feature == OnlineFeature.updates) ...[
                const _Heading('Updates'),
                const UpdateControls(),
              ] else if (feature == OnlineFeature.filmDetails)
                ..._filmTiles(context, online, feature)
              else
                ..._simpleTiles(online, feature),
            const Divider(),
            ListTile(
              title: const Text('Network activity'),
              subtitle: Text(
                store.activity.isEmpty
                    ? 'Nothing has been sent.'
                    : 'Newest first.',
              ),
              trailing: store.activity.isEmpty
                  ? null
                  : TextButton(
                      key: const Key('online-clear-activity'),
                      onPressed: () => _save(store.clearActivity()),
                      child: const Text('Clear'),
                    ),
            ),
            for (final entry in store.activity.take(20))
              ListTile(
                dense: true,
                leading: Icon(
                  entry.ok ? Icons.check_circle_outline : Icons.error_outline,
                  color: entry.ok ? null : theme.colorScheme.error,
                ),
                title: Text('${entry.feature.label} · ${entry.host}'),
                subtitle: Text(
                  '${dateTimeLabel(entry.at)} · Sent ${entry.sent}'
                  '${entry.problem == null ? '' : '\n${entry.problem}'}',
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _filmTiles(
    BuildContext context,
    OnlineServices online,
    OnlineFeature feature,
  ) {
    final store = online.store;
    final master = store.enabled;
    return [
      const _Heading('Films and series'),
      SwitchListTile(
        key: Key('online-${feature.name}'),
        secondary: const Icon(Icons.movie_filter_outlined),
        title: Text(feature.label),
        subtitle: Text('${feature.summary} Sends ${feature.sends}.'),
        value: master && store.featureOn(feature),
        onChanged: master ? (v) => _save(store.setFeature(feature, v)) : null,
      ),
      ListTile(
        key: const Key('online-tmdb-key'),
        leading: const Icon(Icons.key_outlined),
        title: const Text('Your TMDB key'),
        subtitle: Text(
          store.tmdbKey == null
              ? 'Paste the “API Read Access Token” from themoviedb.org. '
                    'Sent only to TMDB.'
              : 'Saved. Sent only to TMDB. Tap to replace it.',
        ),
        onTap: () => unawaited(_enterKey(context, store)),
        trailing: store.tmdbKey == null
            ? null
            : IconButton(
                tooltip: 'Forget the key',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _save(store.setTmdbKey(null)),
              ),
      ),
      if (VideoScope.maybeOf(context) case final video?)
        ListTile(
          leading: const Icon(Icons.cleaning_services_outlined),
          title: const Text('Remove everything downloaded from TMDB'),
          onTap: () => unawaited(
            _save(video.store.removeAllFound()).then((_) {
              if (context.mounted) showMessage(context, 'Removed.');
            }),
          ),
        ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: TmdbCredit(),
      ),
    ];
  }

  Future<void> _enterKey(BuildContext context, OnlineStore store) async {
    final key = await showDialog<String>(
      context: context,
      builder: (_) => const _KeyDialog(),
    );
    if (key == null || key.isEmpty) return;
    try {
      if (!await store.setTmdbKey(key) && context.mounted) {
        showMessage(context, 'That does not look like a TMDB token.');
      }
    } on Exception {
      if (context.mounted) {
        showMessage(context, 'Couldn’t save this setting. Try again.');
      }
    }
  }

  /// A feature that has only a switch: a heading, the switch and what it
  /// sends. It runs when the user asks for it somewhere in the app.
  List<Widget> _simpleTiles(OnlineServices online, OnlineFeature feature) {
    final store = online.store;
    return [
      _Heading(switch (feature) {
        OnlineFeature.lyrics => 'Lyrics',
        OnlineFeature.homeNetwork => 'Devices and servers',
        _ => feature.label,
      }),
      SwitchListTile(
        key: Key('online-${feature.name}'),
        secondary: Icon(switch (feature) {
          OnlineFeature.lyrics => Icons.lyrics_outlined,
          OnlineFeature.streams => Icons.link,
          OnlineFeature.homeNetwork => Icons.lan_outlined,
          _ => Icons.cloud_outlined,
        }),
        title: Text(feature.label),
        subtitle: Text('${feature.summary} Sends ${feature.sends}.'),
        value: store.enabled && store.featureOn(feature),
        onChanged: store.enabled
            ? (v) => _save(store.setFeature(feature, v))
            : null,
      ),
    ];
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

/// Takes the key without showing it.
class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(_text.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Your TMDB key'),
    content: TextField(
      controller: _text,
      autofocus: true,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      decoration: const InputDecoration(labelText: 'API Read Access Token'),
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Save')),
    ],
  );
}
