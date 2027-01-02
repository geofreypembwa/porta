import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../online/home_gate.dart';
import '../../online/network_gateway.dart';
import '../../online/stream_player.dart';
import '../dlna.dart';
import 'media_folder_screen.dart';

/// Looks for media servers on the home network and lists them. Opening this
/// screen searches; nothing else is asked of a server until it is tapped.
class MediaServersScreen extends StatefulWidget {
  const MediaServersScreen({
    super.key,
    required this.gate,
    this.session = EngineStreamSession.new,
  });

  final HomeGate gate;
  final StreamSessionFactory session;

  @override
  State<MediaServersScreen> createState() => _MediaServersScreenState();
}

class _MediaServersScreenState extends State<MediaServersScreen> {
  late final DlnaClient _client = DlnaClient(widget.gate);
  List<MediaServer>? _servers;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_search());
  }

  Future<void> _search() async {
    setState(() {
      _servers = null;
      _problem = null;
    });
    try {
      final servers = await _client.find();
      if (mounted) setState(() => _servers = servers);
    } on OnlineFailure catch (failure) {
      if (mounted) {
        setState(
          () => _problem = failure.problem == OnlineProblem.offline
              ? 'Connect to Wi-Fi to find media servers.'
              : failure.message,
        );
      }
    }
  }

  void _open(MediaServer server) {
    // The person's choice: its folders and files may now be asked for.
    widget.gate.choose(server.control);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MediaFolderScreen(
          client: _client,
          server: server,
          id: '0',
          title: server.name,
          session: widget.session,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final servers = _servers;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Media servers'),
        actions: [
          IconButton(
            tooltip: 'Search again',
            icon: const Icon(Icons.refresh),
            onPressed: servers == null && _problem == null
                ? null
                : () => unawaited(_search()),
          ),
        ],
      ),
      body: _problem != null
          ? _Note(_problem!)
          : servers == null
          ? const Center(
              child: CircularProgressIndicator(semanticsLabel: 'Searching'),
            )
          : servers.isEmpty
          ? const _Note('No media server answered.')
          : ListView(
              padding: EdgeInsets.only(
                bottom: 24 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                for (final server in servers)
                  ListTile(
                    leading: const Icon(Icons.dns_outlined),
                    title: Text(server.name),
                    subtitle: Text(server.control.host),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(server),
                  ),
              ],
            ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}
