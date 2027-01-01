import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../video/video_services.dart';
import '../../media/media_coordinator.dart';
import '../online_feature.dart';
import '../online_services.dart';
import '../online_store.dart';
import '../stream_address.dart';
import '../stream_player.dart';
import 'online_settings_screen.dart';

/// Asks for an address and plays it. While the switch is off it only says so;
/// switching on is done under Connections, in Online features.
Future<void> openStreamAddress(
  BuildContext context, {
  StreamSessionFactory session = EngineStreamSession.new,
}) async {
  final online = OnlineScope.read(context);
  if (online == null) return;
  final navigator = Navigator.of(context);
  if (!online.store.allows(OnlineFeature.streams)) {
    final settings = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stream addresses are off'),
        content: const Text(
          'Switch on “Stream addresses” in Online features to play '
          'an address you type.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
    if (settings == true && navigator.mounted) {
      await navigator.push(
        MaterialPageRoute<void>(builder: (_) => const OnlineSettingsScreen()),
      );
    }
    return;
  }
  final address = await showDialog<Uri>(
    context: context,
    builder: (_) => const _AddressDialog(),
  );
  if (address == null || !navigator.mounted) return;
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => StreamScreen(address: address, session: session),
    ),
  );
}

class _AddressDialog extends StatefulWidget {
  const _AddressDialog();

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  final _text = TextEditingController();
  bool _refused = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _play() {
    final address = streamAddress(_text.text);
    if (address == null) {
      setState(() => _refused = true);
    } else {
      Navigator.of(context).pop(address);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Open a stream address'),
    content: TextField(
      key: const Key('stream-address'),
      controller: _text,
      autofocus: true,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: TextInputType.url,
      decoration: InputDecoration(
        labelText: 'Address',
        hintText: 'https://…',
        errorText: _refused
            ? 'Type a whole address that starts with '
                  '${streamSchemes.map((s) => '$s://').join(', ')}'
            : null,
        errorMaxLines: 4,
      ),
      onSubmitted: (_) => _play(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _play, child: const Text('Play')),
    ],
  );
}

/// Plays one address, typed or picked on a home server. Nothing is kept: no
/// history and no place.
class StreamScreen extends StatefulWidget {
  const StreamScreen({
    super.key,
    required this.address,
    this.title,
    this.feature = OnlineFeature.streams,
    this.session = EngineStreamSession.new,
  });

  final Uri address;

  /// What is shown above the picture; the server's name when not given.
  final String? title;

  /// The switch under which this was opened, for the network activity list.
  final OnlineFeature feature;
  final StreamSessionFactory session;

  @override
  State<StreamScreen> createState() => _StreamScreenState();
}

class _StreamScreenState extends State<StreamScreen>
    with WidgetsBindingObserver {
  late final StreamSession _session = widget.session(widget.address);
  MediaCoordinator? _coordinator;
  OnlineStore? _store;
  bool _started = false;
  bool _listed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _store = OnlineScope.read(context)?.store;
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_changed);
    unawaited(_open(VideoScope.maybeOf(context)));
  }

  Future<void> _open(VideoServices? video) async {
    // One sound at a time: a video and music stop first.
    await video?.playback.pause();
    _coordinator = video?.playback.coordinator;
    await _coordinator?.claim(MediaKind.video);
    if (mounted) await _session.open();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (_listed || _session.status == StreamStatus.connecting) return;
    _listed = true;
    final ready = _session.status == StreamStatus.ready;
    // The host only: an address can carry a password or a private path.
    unawaited(
      _store?.addActivity(
        OnlineActivity(
          at: DateTime.now(),
          feature: widget.feature,
          host: _clip(widget.address.host),
          sent: widget.feature.sends,
          ok: ready,
          problem: ready ? null : 'Could not be played.',
        ),
      ),
    );
  }

  static String _clip(String host) =>
      host.length <= 100 ? host : host.substring(0, 100);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_session.pause());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_changed);
    _session.dispose();
    unawaited(_coordinator?.release(MediaKind.video));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: Text(
        widget.title ?? widget.address.host,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    body: SafeArea(
      child: switch (_session.status) {
        StreamStatus.failed => const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'This address could not be played.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white),
            ),
          ),
        ),
        final status => Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(child: _session.picture),
            if (status == StreamStatus.connecting)
              const CircularProgressIndicator(
                semanticsLabel: 'Connecting',
                color: Colors.white,
              )
            else
              IconButton.filledTonal(
                iconSize: 40,
                tooltip: _session.playing ? 'Pause' : 'Play',
                icon: Icon(
                  _session.playing ? Icons.pause : Icons.play_arrow_rounded,
                ),
                onPressed: () => unawaited(
                  _session.playing ? _session.pause() : _session.play(),
                ),
              ),
          ],
        ),
      },
    ),
  );
}
