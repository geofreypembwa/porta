import 'package:material_ui/material_ui.dart';

import '../../../shared/porta_page_route.dart';
import '../audio_services.dart';
import '../domain/listening_recap.dart';

void openRecap(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const RecapScreen()));

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _plural(int n, String one) => '$n ${n == 1 ? one : '${one}s'}';

/// "12 h 5 min", "42 min" or "0 min".
String recapDuration(int milliseconds) {
  final minutes = (milliseconds / 60000).round();
  final hours = minutes ~/ 60;
  if (hours == 0) return '$minutes min';
  return '$hours h ${minutes % 60} min';
}

/// Your listening over a year, worked out on this device from the time
/// PORTA played your music while Count plays was on.
class RecapScreen extends StatefulWidget {
  const RecapScreen({super.key});

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen> {
  int? _year;

  @override
  Widget build(BuildContext context) {
    final store = AudioScope.of(context).store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final years = store.recapYears;
        final year = _year != null && years.contains(_year)
            ? _year!
            : (years.isEmpty ? DateTime.now().year : years.first);
        final recap = store.recapFor(year);
        return Scaffold(
          appBar: AppBar(title: const Text('Listening recap')),
          body: SafeArea(
            child: !store.countStatistics && years.isEmpty
                ? const _Note(
                    'Turn on Count plays in Audio settings and your recap '
                    'builds up here, on this device only.',
                  )
                : years.isEmpty
                ? const _Note(
                    'Nothing yet. Play some music and come back: your recap '
                    'builds up here, on this device only.',
                  )
                : _Body(
                    recap: recap,
                    years: years,
                    year: year,
                    onYear: (value) => setState(() => _year = value),
                    counting: store.countStatistics,
                  ),
          ),
        );
      },
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

class _Body extends StatelessWidget {
  const _Body({
    required this.recap,
    required this.years,
    required this.year,
    required this.onYear,
    required this.counting,
  });

  final RecapYear recap;
  final List<int> years;
  final int year;
  final ValueChanged<int> onYear;
  final bool counting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tracks = recap.topTracks();
    final artists = recap.topArtists();
    final most = recap.monthMilliseconds.fold<int>(1, (a, b) => b > a ? b : a);
    final busiest = recap.busiestMonth;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (years.length > 1)
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final value in years)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: ValueKey('recap-year-$value'),
                      label: Text('$value'),
                      selected: value == year,
                      onSelected: (_) => onYear(value),
                    ),
                  ),
              ],
            ),
          ),
        if (!counting)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Count plays is off, so new listening is not added.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        Text('$year', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          recapDuration(recap.milliseconds),
          key: const ValueKey('recap-total'),
          style: theme.textTheme.displaySmall?.copyWith(
            color: colors.primary,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          'listened · ${_plural(recap.plays, 'play')} · '
          '${_plural(recap.tracks.length, 'track')} · '
          '${_plural(recap.artists.length, 'artist')}',
        ),
        if (busiest != null) ...[
          const SizedBox(height: 4),
          Text('Busiest month: ${_monthNames[busiest - 1]}'),
        ],
        const SizedBox(height: 20),
        SizedBox(
          height: 96,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 12; i++)
                Expanded(
                  child: Tooltip(
                    message:
                        '${_monthNames[i]}: '
                        '${recapDuration(recap.monthMilliseconds[i])}',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            height:
                                4 + 64 * (recap.monthMilliseconds[i] / most),
                            decoration: BoxDecoration(
                              color: recap.monthMilliseconds[i] == 0
                                  ? colors.outlineVariant
                                  : colors.primary,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _monthNames[i].substring(0, 1),
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text('Top tracks', style: theme.textTheme.titleMedium),
        for (var i = 0; i < tracks.length; i++)
          ListTile(
            key: ValueKey('recap-track-$i'),
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(child: Text('${i + 1}')),
            title: Text(tracks[i].title, maxLines: 1),
            subtitle: Text(
              '${tracks[i].artist.isEmpty ? 'Unknown artist' : tracks[i].artist}'
              ' · ${recapDuration(tracks[i].milliseconds)}'
              ' · ${_plural(tracks[i].plays, 'play')}',
              maxLines: 1,
            ),
          ),
        const SizedBox(height: 12),
        Text('Top artists', style: theme.textTheme.titleMedium),
        for (var i = 0; i < artists.length; i++)
          ListTile(
            key: ValueKey('recap-artist-$i'),
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(child: Text('${i + 1}')),
            title: Text(artists[i].$1, maxLines: 1),
            subtitle: Text(recapDuration(artists[i].$2)),
          ),
      ],
    );
  }
}
