import 'package:material_ui/material_ui.dart';

import '../../shared/messages.dart';
import '../audio/audio_services.dart';
import '../documents/document_services.dart';
import '../video/video_services.dart';

/// Where one kind's Continue cards appear.
enum _Place {
  both,
  homeOnly,
  sectionOnly,
  off;

  static _Place of({required bool home, required bool own}) =>
      home ? (own ? both : homeOnly) : (own ? sectionOnly : off);

  bool get home => this == both || this == homeOnly;
  bool get own => this == both || this == sectionOnly;

  String label(String name) => switch (this) {
    both => 'Home and $name',
    homeOnly => 'Home only',
    sectionOnly => '$name only',
    off => 'Off',
  };
}

/// One place to choose where the Continue rows appear, or turn them off.
class ContinueSettingsScreen extends StatelessWidget {
  const ContinueSettingsScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context)
      .push<void>(
        MaterialPageRoute(builder: (_) => const ContinueSettingsScreen()),
      );

  Future<void> _save(
    BuildContext context,
    Iterable<Future<void>> Function() changes,
  ) async {
    try {
      await Future.wait(changes());
    } on Exception {
      if (context.mounted) showMessage(context, 'Couldn’t save the setting.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context).store;
    final video = VideoScope.of(context).store;
    final documents = DocumentScope.of(context).store;
    return Scaffold(
      appBar: AppBar(title: const Text('Continue where you left off')),
      body: ListenableBuilder(
        listenable: Listenable.merge([audio, video, documents]),
        builder: (context, _) {
          Widget kind(
            String title,
            String section,
            bool home,
            bool own,
            Future<void> Function(bool) setHome,
            Future<void> Function(bool) setOwn,
          ) => ListTile(
            title: Text(title),
            trailing: DropdownButton<_Place>(
              value: _Place.of(home: home, own: own),
              onChanged: (place) => _save(
                context,
                () => [setHome(place!.home), setOwn(place.own)],
              ),
              items: [
                for (final place in _Place.values)
                  DropdownMenuItem(
                    value: place,
                    child: Text(place.label(section)),
                  ),
              ],
            ),
          );
          return ListView(
            children: [
              SwitchListTile(
                title: const Text('Show Continue'),
                subtitle: const Text('Everywhere, all three at once.'),
                value:
                    audio.continueHome ||
                    audio.continueRow ||
                    video.settings.continueHome ||
                    video.settings.continueRow ||
                    documents.continueHome ||
                    documents.resumeCard,
                onChanged: (next) => _save(
                  context,
                  () => [
                    audio.setContinueHome(next),
                    audio.setContinueRow(next),
                    video.updateSettings({
                      'continueHome': next,
                      'continueRow': next,
                    }),
                    documents.setContinueHome(next),
                    documents.setResumeCard(next),
                  ],
                ),
              ),
              const Divider(),
              kind(
                'Listening',
                'Audio',
                audio.continueHome,
                audio.continueRow,
                audio.setContinueHome,
                audio.setContinueRow,
              ),
              kind(
                'Watching',
                'Videos',
                video.settings.continueHome,
                video.settings.continueRow,
                (value) => video.updateSettings({'continueHome': value}),
                (value) => video.updateSettings({'continueRow': value}),
              ),
              kind(
                'Reading',
                'Documents',
                documents.continueHome,
                documents.resumeCard,
                documents.setContinueHome,
                documents.setResumeCard,
              ),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Choose where each kind appears. Turning one off keeps your '
                  'places. Opening a file still follows the Resume settings.',
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
