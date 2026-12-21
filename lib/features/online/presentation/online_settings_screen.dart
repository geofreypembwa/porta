import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/app_info.dart';
import '../network_gateway.dart';
import '../online_feature.dart';
import '../online_services.dart';
import '../online_store.dart';
import '../update_checker.dart';

/// Settings → Online features: the master switch, one switch per feature, a
/// button to check for updates now, and the list of what PORTA sent.
class OnlineSettingsScreen extends StatefulWidget {
  const OnlineSettingsScreen({super.key});

  @override
  State<OnlineSettingsScreen> createState() => _OnlineSettingsScreenState();
}

class _OnlineSettingsScreenState extends State<OnlineSettingsScreen> {
  bool _checking = false;
  UpdateInfo? _result;
  String? _problem;

  Future<void> _save(Future<void> operation) async {
    try {
      await operation;
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t save this setting. Try again.'),
          ),
        );
      }
    }
  }

  Future<void> _check(OnlineServices online) async {
    setState(() {
      _checking = true;
      _problem = null;
      _result = null;
    });
    try {
      final info = await online.updates.check();
      if (mounted) setState(() => _result = info);
    } on OnlineFailure catch (failure) {
      if (mounted) setState(() => _problem = failure.message);
    } finally {
      if (mounted) setState(() => _checking = false);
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
              title: Text('PORTA is offline unless you say otherwise'),
              subtitle: Text(
                'Nothing here runs until you turn it on. When it does, PORTA talks only to the hosts named below, over HTTPS, sends no account, device or location details, and never sends file names or paths. Previewing a file never uses the network.',
              ),
            ),
            SwitchListTile(
              key: const Key('online-master'),
              secondary: const Icon(Icons.public),
              title: const Text('Allow online features'),
              subtitle: Text(
                store.enabled
                    ? 'On. Each feature below still has its own switch.'
                    : 'Off. PORTA makes no network requests.',
              ),
              value: store.enabled,
              onChanged: (value) => _save(store.setEnabled(value)),
            ),
            for (final feature in OnlineFeature.values.where((f) => f.built))
              if (feature == OnlineFeature.updates)
                ..._featureTiles(context, online, feature)
              else
                ..._simpleTiles(online, feature),
            const Divider(),
            ListTile(
              title: const Text('Network activity'),
              subtitle: Text(
                store.activity.isEmpty
                    ? 'Nothing has been sent.'
                    : 'The last ${store.activity.length} requests, newest first.',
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
                  '${_time(entry.at)} · Sent ${entry.sent}'
                  '${entry.problem == null ? '' : '\n${entry.problem}'}',
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// A feature that has only a switch: a heading, the switch and what it
  /// sends. It runs when the user asks for it somewhere in the app.
  List<Widget> _simpleTiles(OnlineServices online, OnlineFeature feature) {
    final store = online.store;
    return [
      _Heading(switch (feature) {
        OnlineFeature.lyrics => 'Lyrics',
        _ => feature.label,
      }),
      SwitchListTile(
        key: Key('online-${feature.name}'),
        secondary: Icon(switch (feature) {
          OnlineFeature.lyrics => Icons.lyrics_outlined,
          _ => Icons.cloud_outlined,
        }),
        title: Text(feature.label),
        subtitle: Text(
          '${feature.summary} Only when you ask, from a song’s lyrics page. '
          'Talks to ${feature.hosts.join(', ')}. Sends ${feature.sends}, '
          'never a file name.',
        ),
        value: store.featureOn(feature),
        onChanged: store.enabled
            ? (v) => _save(store.setFeature(feature, v))
            : null,
      ),
    ];
  }

  List<Widget> _featureTiles(
    BuildContext context,
    OnlineServices online,
    OnlineFeature feature,
  ) {
    final store = online.store;
    final theme = Theme.of(context);
    final master = store.enabled;
    final on = master && store.featureOn(feature);
    return [
      const _Heading('Updates'),
      SwitchListTile(
        key: const Key('online-updates'),
        secondary: const Icon(Icons.system_update_alt),
        title: Text(feature.label),
        subtitle: Text(
          '${feature.summary} Talks to ${feature.hosts.join(', ')}. Sends ${feature.sends}.',
        ),
        value: store.featureOn(feature),
        onChanged: master ? (v) => _save(store.setFeature(feature, v)) : null,
      ),
      SwitchListTile(
        key: const Key('online-auto'),
        secondary: const SizedBox(width: 24),
        title: const Text('Check once a day when PORTA opens'),
        value: store.autoCheck,
        onChanged: on ? (v) => _save(store.setAutoCheck(v)) : null,
      ),
      ListTile(
        key: const Key('online-check-now'),
        leading: _checking
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh),
        title: const Text('Check for updates now'),
        subtitle: Text(_checkSubtitle(store, portaVersion)),
        enabled: on && !_checking,
        onTap: on && !_checking ? () => _check(online) : null,
      ),
      if (_problem != null)
        ListTile(
          leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
          title: Text(_problem!),
        ),
      if (_result case final info?) ..._resultTiles(info),
    ];
  }

  List<Widget> _resultTiles(UpdateInfo info) {
    if (info.latest == null) {
      return const [
        ListTile(
          leading: Icon(Icons.info_outline),
          title: Text('No release has been published yet.'),
        ),
      ];
    }
    if (!info.isNewer) {
      return [
        ListTile(
          leading: const Icon(Icons.check_circle_outline),
          title: Text('PORTA ${info.current} is up to date.'),
        ),
      ];
    }
    final page = info.pageUrl;
    return [
      ListTile(
        key: const Key('online-update-available'),
        leading: const Icon(Icons.new_releases_outlined),
        title: Text('PORTA ${info.latest} is available'),
        subtitle: Text(
          '${info.notes == null ? '' : '${_firstLine(info.notes!)}\n'}'
          'You have ${info.current}. Open this page in your browser to download it:\n${page ?? ''}',
        ),
        trailing: page == null
            ? null
            : IconButton(
                key: const Key('online-copy-link'),
                tooltip: 'Copy link',
                icon: const Icon(Icons.copy),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: '$page'));
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Link copied.')),
                    );
                  }
                },
              ),
      ),
    ];
  }

  String _checkSubtitle(OnlineStore store, String current) {
    final last = store.lastCheck;
    final seen = store.latestVersion;
    final parts = <String>['You have $current.'];
    if (last != null) {
      parts.add(
        'Last checked ${_time(last)}'
        '${seen == null ? '' : ', newest release $seen'}.',
      );
    }
    return parts.join(' ');
  }

  static String _firstLine(String text) {
    final line = text.trim().split('\n').first.trim();
    return line.length > 120 ? '${line.substring(0, 120)}…' : line;
  }

  static String _time(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)} ${two(at.hour)}:${two(at.minute)}';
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
