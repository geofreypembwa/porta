import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/messages.dart';
import '../../files/file_access.dart';
import '../../files/file_details.dart';
import '../../files/system_file_picker.dart';
import '../../online/home_gate.dart';
import '../../online/network_gateway.dart';
import '../../online/online_feature.dart';
import '../../online/online_services.dart';
import '../../online/presentation/online_settings_screen.dart';
import '../cast_session.dart';
import '../dlna_renderer.dart';

typedef CastOpener = Future<SelectedFile?> Function(
  Uri reference,
  FileDetails details,
);

/// Opens "Cast to TV" for one file. While Home network is off it only says so;
/// nothing is searched.
Future<void> openCast(
  BuildContext context, {
  required Uri reference,
  required FileDetails details,
  required String title,
  Duration from = Duration.zero,
  CastOpener open = reopenFile,
}) async {
  final online = OnlineScope.read(context);
  if (online == null) return;
  final navigator = Navigator.of(context);
  if (!online.store.allows(OnlineFeature.homeNetwork)) {
    final settings = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Home network is off'),
        content: const Text(
          'Switch on “Home network” in Online features to find TVs.',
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
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => CastScreen(
        gate: online.home,
        reference: reference,
        details: details,
        title: title,
        from: from,
        open: open,
      ),
    ),
  );
}

/// Picks a TV, then controls what plays on it. Leaving the screen stops.
class CastScreen extends StatefulWidget {
  const CastScreen({
    super.key,
    required this.gate,
    required this.reference,
    required this.details,
    required this.title,
    this.from = Duration.zero,
    this.open = reopenFile,
  });

  final HomeGate gate;
  final Uri reference;
  final FileDetails details;
  final String title;
  final Duration from;
  final CastOpener open;

  @override
  State<CastScreen> createState() => _CastScreenState();
}

class _CastScreenState extends State<CastScreen> {
  late Future<List<Renderer>> _found = _search();
  CastSession? _session;
  var _showTitle = false;
  var _opening = false;

  /// Where the slider is held, before the TV is told.
  Duration? _dragged;

  Future<List<Renderer>> _search() => DlnaRenderers(widget.gate).find();

  Future<void> _cast(Renderer tv) async {
    if (_opening) return;
    _opening = true;
    try {
      OpenCastFile? file;
      try {
        final selection = await widget.open(widget.reference, widget.details);
        if (selection != null) file = await openCastFile(selection);
      } on Exception {
        // Said below.
      }
      if (!mounted) {
        await file?.release();
        return;
      }
      if (file == null) {
        showMessage(context, 'PORTA cannot cast this file.');
        return;
      }
      final session = CastSession(
        gate: widget.gate,
        tv: tv,
        file: file,
        title: _showTitle ? widget.title : null,
      );
      setState(() => _session = session);
      unawaited(session.start(from: widget.from));
    } finally {
      _opening = false;
    }
  }

  void _chooseAgain() {
    final session = _session;
    setState(() {
      _session = null;
      _found = _search();
    });
    session?.dispose();
  }

  @override
  void dispose() {
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return Scaffold(
      appBar: AppBar(title: const Text('Cast to TV')),
      body: SafeArea(
        top: false,
        child: session == null
            ? _choices()
            : ListenableBuilder(
                listenable: session,
                builder: (context, _) => _controls(session),
              ),
      ),
    );
  }

  Widget _choices() => FutureBuilder<List<Renderer>>(
    future: _found,
    builder: (context, snapshot) {
      final searching = snapshot.connectionState != ConnectionState.done;
      final tvs = snapshot.data ?? const <Renderer>[];
      final error = snapshot.error;
      return ListView(
        children: [
          SwitchListTile(
            title: const Text('Show the title on the TV'),
            value: _showTitle,
            onChanged: (value) => setState(() => _showTitle = value),
          ),
          const Divider(height: 1),
          if (searching)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (tvs.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                error is OnlineFailure
                    ? error.message
                    : 'No TV found. It must be on the same Wi-Fi.',
                textAlign: TextAlign.center,
              ),
            )
          else
            for (final tv in tvs)
              ListTile(
                leading: const Icon(Icons.tv),
                title: Text(tv.name),
                onTap: () => unawaited(_cast(tv)),
              ),
          if (!searching)
            Center(
              child: TextButton.icon(
                onPressed: () => setState(() => _found = _search()),
                icon: const Icon(Icons.refresh),
                label: const Text('Search again'),
              ),
            ),
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'The stream is not encrypted: others on this Wi-Fi could see it.',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      );
    },
  );

  Widget _controls(CastSession session) {
    final length = session.length ?? Duration.zero;
    final at = _dragged ?? session.position;
    final ready =
        !session.ended &&
        (session.state == RendererState.playing ||
            session.state == RendererState.paused);
    final status =
        session.problem ??
        (session.ended
            ? 'Casting stopped.'
            : switch (session.state) {
                RendererState.playing => 'Playing',
                RendererState.paused => 'Paused',
                _ => 'Connecting…',
              });
    String time(Duration value) => upnpTime(value);
    void jump(int seconds) {
      var to = session.position + Duration(seconds: seconds);
      if (to < Duration.zero) to = Duration.zero;
      unawaited(session.seek(to));
    }

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Icon(Icons.tv, size: 64),
        const SizedBox(height: 12),
        Text(
          session.tv.name,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Text(widget.title, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          child: Text(status, textAlign: TextAlign.center),
        ),
        if (length > Duration.zero) ...[
          Slider(
            max: length.inSeconds.toDouble(),
            value: at.inSeconds.clamp(0, length.inSeconds).toDouble(),
            onChanged: ready
                ? (value) => setState(
                    () => _dragged = Duration(seconds: value.round()),
                  )
                : null,
            onChangeEnd: (value) {
              setState(() => _dragged = null);
              unawaited(session.seek(Duration(seconds: value.round())));
            },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [Text(time(at)), Text(time(length))],
          ),
        ],
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Back 10 seconds',
              iconSize: 32,
              onPressed: ready ? () => jump(-10) : null,
              icon: const Icon(Icons.replay_10),
            ),
            IconButton.filled(
              tooltip: session.state == RendererState.playing
                  ? 'Pause'
                  : 'Play',
              iconSize: 40,
              onPressed: ready ? () => unawaited(session.playPause()) : null,
              icon: Icon(
                session.state == RendererState.playing
                    ? Icons.pause
                    : Icons.play_arrow,
              ),
            ),
            IconButton(
              tooltip: 'Forward 30 seconds',
              iconSize: 32,
              onPressed: ready ? () => jump(30) : null,
              icon: const Icon(Icons.forward_30),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (session.ended)
          Center(
            child: OutlinedButton(
              onPressed: _chooseAgain,
              child: const Text('Choose a TV'),
            ),
          )
        else
          Center(
            child: FilledButton.icon(
              onPressed: () => unawaited(session.stop()),
              icon: const Icon(Icons.stop),
              label: const Text('Stop casting'),
            ),
          ),
        const SizedBox(height: 16),
        const Text(
          'Casting stops when you leave this screen.',
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
