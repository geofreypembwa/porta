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
            'No account, ads or analytics. Your history stays on this device. '
            'PORTA goes online only if you turn on Online features.',
          ),
        ),
        ListTile(
          title: const Text('Open-source licenses'),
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
