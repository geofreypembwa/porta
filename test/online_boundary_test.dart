import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every request to the internet goes through `NetworkGateway`, which checks
/// the user's choice, the host and the size. This test keeps it that way: no
/// other file in `lib/` may open a connection or load a picture from a URL.
void main() {
  test('only lib/features/online reaches for the network', () {
    final banned = <String, RegExp>{
      'HttpClient': RegExp(r'\bHttpClient\s*\('),
      'package:http': RegExp(r'''package:(http|dio)/'''),
      'Image.network': RegExp(r'\bImage\.network\b'),
      'NetworkImage': RegExp(r'\bNetworkImage\b'),
      'Socket': RegExp(r'\b(?:Secure)?Socket\.connect\b'),
      'WebSocket': RegExp(r'\bWebSocket\.connect\b'),
      'RawDatagramSocket': RegExp(r'\bRawDatagramSocket\.bind\b'),
      'server socket': RegExp(
        r'\b(?:Server|SecureServer)Socket\.bind\b|\bHttpServer\.bind',
      ),
      'Uri.https': RegExp(r'\bUri\.https?\s*\('),
    };
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path.startsWith('lib/features/online/')) continue;
      final lines = entity.readAsLinesSync();
      for (final (i, line) in lines.indexed) {
        if (line.trimLeft().startsWith('//')) continue;
        for (final MapEntry(:key, :value) in banned.entries) {
          if (value.hasMatch(line)) offenders.add('$path:${i + 1} uses $key');
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('the manifest asks for the internet only once, for Online features', () {
    final main = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(RegExp('permission.INTERNET').allMatches(main), hasLength(1));
    expect(main, contains('android:usesCleartextTraffic="false"'));
  });
}
