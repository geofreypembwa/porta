import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/app_info.dart';
import '../../../shared/file_labels.dart';
import '../../../shared/messages.dart';
import '../../online/network_gateway.dart';
import '../../online/online_feature.dart';
import '../../online/online_services.dart';
import '../../online/online_store.dart';
import '../../online/update_checker.dart';
import 'update_tile.dart';

/// The update switches, Check now and what it found. Shown on the Online
/// features page and on App updates. Opening it changes nothing.
class UpdateControls extends StatefulWidget {
  const UpdateControls({super.key});

  @override
  State<UpdateControls> createState() => _UpdateControlsState();
}

class _UpdateControlsState extends State<UpdateControls>
    with AutomaticKeepAliveClientMixin {
  bool _checking = false;
  UpdateInfo? _result;
  String? _problem;

  /// What was found stays while the page is scrolled elsewhere.
  @override
  bool get wantKeepAlive => true;

  Future<void> _save(Future<void> operation) async {
    try {
      await operation;
    } on Exception {
      if (mounted) {
        showMessage(context, 'Couldn’t save this setting. Try again.');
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
    super.build(context);
    final online = OnlineScope.of(context);
    final store = online.store;
    return ListenableBuilder(
      listenable: Listenable.merge([store, online.updater]),
      builder: (context, _) {
        const feature = OnlineFeature.updates;
        final theme = Theme.of(context);
        final master = store.enabled;
        final on = master && store.featureOn(feature);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const Key('online-updates'),
              secondary: const Icon(Icons.system_update_alt),
              title: Text(feature.label),
              subtitle: Text('${feature.summary} Sends ${feature.sends}.'),
              value: on,
              onChanged: master
                  ? (v) => _save(store.setFeature(feature, v))
                  : null,
            ),
            SwitchListTile(
              key: const Key('online-auto'),
              secondary: const SizedBox(width: 24),
              title: const Text('Check once a day when PORTA opens'),
              // Only where PORTA can install an update does it fetch one.
              subtitle: online.updater.abi == null
                  ? null
                  : const Text('Downloads on Wi-Fi only.'),
              value: on && store.autoCheck,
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
                leading: Icon(
                  Icons.error_outline,
                  color: theme.colorScheme.error,
                ),
                title: Text(_problem!),
              ),
            if (_result case final info?) ..._resultTiles(online, info),
            // What the daily check found, before any tap here.
            if (_result == null)
              if (online.updater.plan case final plan?)
                UpdateTile(
                  updater: online.updater,
                  plan: plan,
                  current: portaVersion,
                ),
          ],
        );
      },
    );
  }

  List<Widget> _resultTiles(OnlineServices online, UpdateInfo info) {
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
    final plan = online.updater.planFor(info);
    if (plan != null) {
      return [
        UpdateTile(
          updater: online.updater,
          plan: plan,
          current: '${info.current}',
          notes: info.notes == null ? null : _firstLine(info.notes!),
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
                    showMessage(context, 'Link copied.');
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
        'Last checked ${dateTimeLabel(last)}'
        '${seen == null ? '' : ', newest release $seen'}.',
      );
    }
    return parts.join(' ');
  }

  static String _firstLine(String text) {
    final line = text.trim().split('\n').first.trim();
    return line.length > 120 ? '${line.substring(0, 120)}…' : line;
  }
}
