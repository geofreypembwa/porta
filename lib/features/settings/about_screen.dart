import 'package:material_ui/material_ui.dart';

import '../../app/app_info.dart';
import '../../app/porta_theme.dart';
import '../../shared/porta_brand.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('About PORTA')),
    body: ListView(
      padding: EdgeInsets.fromLTRB(
        24,
        24,
        24,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        const Center(child: PortaBrand(stacked: true, size: 72)),
        const SizedBox(height: 14),
        const Text(portaTagline, textAlign: TextAlign.center),
        const SizedBox(height: 20),
        const ListTile(
          title: Text('Version'),
          subtitle: Text('$portaVersion (build $portaBuildNumber)'),
        ),
        const ListTile(
          title: Text('Privacy'),
          subtitle: Text(
            'PORTA opens files you choose, and, if you turn on All files access in Android, finds files on this device by name. Local previews need no account and nothing is uploaded. PORTA has no ads or analytics. It makes no network requests unless you turn on Online features in Settings, and then only to the hosts listed there. History, favorites and collections stay on this device.',
          ),
        ),
        ListTile(
          title: const Text('Open-source licenses'),
          subtitle: const Text('Libraries and fonts used by PORTA'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showLicensePage(
            context: context,
            applicationName: 'PORTA',
            applicationVersion: portaVersion,
            applicationLegalese: 'A BRISK project',
          ),
        ),
        const ListTile(title: Text('A BRISK project')),
      ],
    ),
  );
}
