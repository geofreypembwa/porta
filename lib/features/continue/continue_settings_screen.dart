import 'package:material_ui/material_ui.dart';

import '../../shared/messages.dart';
import '../audio/audio_services.dart';
import '../documents/document_services.dart';
import '../video/video_services.dart';

/// One place to turn the Continue rows on or off, all at once or by kind.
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
    Future<void> setVideo(bool value) =>
        video.updateSettings({'continueRow': value});
    return Scaffold(
      appBar: AppBar(title: const Text('Continue where you left off')),
      body: ListenableBuilder(
        listenable: Listenable.merge([audio, video, documents]),
        builder: (context, _) {
          Widget kind(
            String title,
            String subtitle,
            bool value,
            Future<void> Function(bool) set,
          ) => SwitchListTile(
            title: Text(title),
            subtitle: Text(subtitle),
            value: value,
            onChanged: (next) => _save(context, () => [set(next)]),
          );
          return ListView(
            children: [
              SwitchListTile(
                title: const Text('Show Continue'),
                subtitle: const Text('All three at once.'),
                value:
                    audio.continueRow ||
                    video.settings.continueRow ||
                    documents.resumeCard,
                onChanged: (next) => _save(
                  context,
                  () => [
                    audio.setContinueRow(next),
                    setVideo(next),
                    documents.setResumeCard(next),
                  ],
                ),
              ),
              const Divider(),
              kind(
                'Continue listening',
                'On Home and in Audio.',
                audio.continueRow,
                audio.setContinueRow,
              ),
              kind(
                'Continue watching',
                'On Home and in Videos.',
                video.settings.continueRow,
                setVideo,
              ),
              kind(
                'Continue reading',
                'On Home and in Documents.',
                documents.resumeCard,
                documents.setResumeCard,
              ),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Turning a row off keeps your places. Opening a file still '
                  'follows the Resume settings.',
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
