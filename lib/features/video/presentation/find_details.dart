import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../online/film_finder.dart';
import '../../online/network_gateway.dart';
import '../../online/online_feature.dart';
import '../../online/online_services.dart';
import '../data/video_store.dart';
import '../domain/found_details.dart';

/// TMDB's logo and the notice its terms ask for, wherever its details show.
class TmdbCredit extends StatelessWidget {
  const TmdbCredit({super.key});

  static const notice =
      'This product uses the TMDB API but is not endorsed or certified by TMDB.';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      Image.asset('assets/tmdb/logo.png', width: 110, semanticLabel: 'TMDB'),
      Text(notice, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

/// The "Find details" button of a film or a series, and "Remove" once there
/// are some. [title] is only a suggestion: the viewer sees and can change
/// what is sent. Hidden where PORTA has no online services.
class FindDetailsButtons extends StatelessWidget {
  const FindDetailsButtons({
    super.key,
    required this.store,
    required this.foundKey,
    required this.title,
    required this.series,
  });

  final VideoStore store;
  final String foundKey;
  final String title;
  final bool series;

  @override
  Widget build(BuildContext context) {
    final online = OnlineScope.read(context);
    if (online == null) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.travel_explore_outlined),
          label: const Text('Find details'),
          onPressed: () => unawaited(
            showDialog<void>(
              context: context,
              builder: (_) => _FindDialog(
                online: online,
                store: store,
                foundKey: foundKey,
                title: title,
                series: series,
              ),
            ),
          ),
        ),
        if (store.found(foundKey) != null)
          TextButton(
            onPressed: () => unawaited(store.removeFound([foundKey])),
            child: const Text('Remove downloaded details'),
          ),
      ],
    );
  }
}

class _FindDialog extends StatefulWidget {
  const _FindDialog({
    required this.online,
    required this.store,
    required this.foundKey,
    required this.title,
    required this.series,
  });

  final OnlineServices online;
  final VideoStore store;
  final String foundKey;
  final String title;
  final bool series;

  @override
  State<_FindDialog> createState() => _FindDialogState();
}

class _FindDialogState extends State<_FindDialog> {
  // A field's limit does not shorten what it starts with, and a longer title
  // would find nothing.
  late final _title = TextEditingController(
    text: widget.title.length > FilmFinder.maxTitle
        ? widget.title.substring(0, FilmFinder.maxTitle)
        : widget.title,
  );
  List<FilmMatch>? _matches;
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  /// Why nothing can be sent yet, or null when it can.
  String? get _notReady {
    final store = widget.online.store;
    if (!store.allows(OnlineFeature.filmDetails)) {
      return 'Turn on “${OnlineFeature.filmDetails.label}” in Settings → '
          'Online features. Nothing is sent until you do.';
    }
    if (store.tmdbKey == null) {
      return 'Add your TMDB key in Settings → Online features first.';
    }
    return null;
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await work();
    } on OnlineFailure catch (failure) {
      _problem = failure.status == 401
          ? 'TMDB did not accept your key.'
          : failure.message;
    } on VideoStoreFailure {
      _problem = 'Couldn’t save that. Try again.';
    } on FileSystemException {
      _problem = 'Couldn’t save the cover. Is there room on the device?';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _search() => _run(() async {
    final found = await widget.online.films.search(
      _title.text,
      series: widget.series,
    );
    _matches = found;
  });

  Future<void> _take(FilmMatch match) => _run(() async {
    Uint8List? picture;
    try {
      picture = await widget.online.films.poster(match);
    } on OnlineFailure {
      // The description is still worth keeping without its cover.
    }
    await widget.store.setFound(
      widget.foundKey,
      FoundDetails(
        id: match.id,
        title: match.title,
        year: match.year,
        overview: match.overview,
        at: DateTime.now(),
      ),
      picture: picture,
    );
    if (mounted) Navigator.of(context).pop();
  });

  @override
  Widget build(BuildContext context) {
    final notReady = _notReady;
    final small = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      title: const Text('Find details'),
      content: SizedBox(
        width: 420,
        child: notReady != null
            ? Text(notReady)
            : ListView(
                shrinkWrap: true,
                children: [
                  TextField(
                    controller: _title,
                    maxLength: FilmFinder.maxTitle,
                    decoration: InputDecoration(
                      labelText: widget.series ? 'Series title' : 'Film title',
                      helperText: 'Only this title is sent to TMDB.',
                    ),
                    onSubmitted: (_) => unawaited(_search()),
                  ),
                  if (_busy) const LinearProgressIndicator(),
                  if (_problem case final problem?) Text(problem),
                  if (_matches case final matches?)
                    if (matches.isEmpty)
                      const Text('TMDB knows nothing by that title.')
                    else
                      for (final match in matches)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            [
                              match.title,
                              if (match.year != null) '(${match.year})',
                            ].join(' '),
                          ),
                          subtitle: Text(
                            match.overview,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: small,
                          ),
                          onTap: _busy ? null : () => unawaited(_take(match)),
                        ),
                  const SizedBox(height: 12),
                  const TmdbCredit(),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (notReady == null)
          FilledButton(
            onPressed: _busy ? null : () => unawaited(_search()),
            child: const Text('Search'),
          ),
      ],
    );
  }
}
