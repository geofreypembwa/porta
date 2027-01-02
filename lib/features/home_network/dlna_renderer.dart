import 'dart:convert';

import 'package:xml/xml.dart';

import '../online/home_gate.dart';
import '../online/network_gateway.dart';

/// A DLNA/UPnP TV or speaker that answered a search.
class Renderer {
  const Renderer({required this.name, required this.control, this.connection});

  final String name;

  /// Where it is told to play and stop, on the same device.
  final Uri control;

  /// Where it says what it can play, when it does.
  final Uri? connection;
}

/// What the TV says it is doing.
enum RendererState { playing, paused, stopped, busy, unknown }

const _renderer = 'urn:schemas-upnp-org:device:MediaRenderer:1';
const _transport = 'urn:schemas-upnp-org:service:AVTransport:1';
const _manager = 'urn:schemas-upnp-org:service:ConnectionManager:1';

/// Finds TVs and tells the chosen one what to play. Everything a TV says is
/// untrusted: sizes are capped and an address that is not plain HTTP on that
/// TV is dropped.
class DlnaRenderers {
  DlnaRenderers(this.gate);

  final HomeGate gate;

  /// The TVs that answer on this network.
  Future<List<Renderer>> find() async {
    final devices = await gate.search(_renderer);
    final found = await Future.wait(devices.take(16).map(_describe));
    return found.nonNulls.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<Renderer?> _describe(HomeFind device) async {
    try {
      final response = await gate.describe(device);
      return parseRenderer(response.text, device.description);
    } on OnlineFailure {
      return null;
    }
  }

  /// Whether [tv] says it plays [type]. Null when it does not say.
  Future<bool?> accepts(Renderer tv, String type) async {
    final connection = tv.connection;
    if (connection == null) return null;
    final String answer;
    try {
      answer = await _ask(
        connection,
        _manager,
        'GetProtocolInfo',
        sends: 'a question about what it plays',
      );
    } on OnlineFailure {
      return null;
    }
    return parseAccepts(answer, type);
  }

  /// Gives [tv] the address of the file, with [title] when the person wants it
  /// shown.
  Future<void> load(
    Renderer tv,
    Uri file, {
    required String type,
    required int length,
    String? title,
  }) => _ask(
    tv.control,
    _transport,
    'SetAVTransportURI',
    arguments: {
      'InstanceID': '0',
      'CurrentURI': '$file',
      'CurrentURIMetaData': metadata(
        file,
        type: type,
        length: length,
        title: title,
      ),
    },
    sends: title == null
        ? 'the address of the file to play'
        : 'the address of the file to play and its title',
  );

  Future<void> play(Renderer tv) => _tell(tv, 'Play', {'Speed': '1'});

  Future<void> pause(Renderer tv) => _tell(tv, 'Pause');

  Future<void> stop(Renderer tv) => _tell(tv, 'Stop');

  Future<void> seek(Renderer tv, Duration to) =>
      _tell(tv, 'Seek', {'Unit': 'REL_TIME', 'Target': upnpTime(to)});

  Future<void> _tell(
    Renderer tv,
    String action, [
    Map<String, String> more = const {},
  ]) => _ask(
    tv.control,
    _transport,
    action,
    arguments: {'InstanceID': '0', ...more},
    sends: 'a playback command',
  );

  Future<RendererState> state(Renderer tv) async => parseState(
    await _ask(
      tv.control,
      _transport,
      'GetTransportInfo',
      arguments: {'InstanceID': '0'},
      sends: 'a question about playback',
      record: false,
    ),
  );

  /// Where the TV is in the file, and how long it says the file is.
  Future<({Duration? at, Duration? length})> position(Renderer tv) async =>
      parsePosition(
        await _ask(
          tv.control,
          _transport,
          'GetPositionInfo',
          arguments: {'InstanceID': '0'},
          sends: 'a question about playback',
          record: false,
        ),
      );

  Future<String> _ask(
    Uri control,
    String service,
    String action, {
    Map<String, String> arguments = const {},
    required String sends,
    bool record = true,
  }) async {
    final response = await gate.send(
      control,
      method: 'POST',
      headers: {
        'content-type': 'text/xml; charset="utf-8"',
        'soapaction': '"$service#$action"',
      },
      body: soapRequest(service, action, arguments),
      sends: sends,
      record: record,
      maxBytes: 256 << 10,
    );
    return response.text;
  }
}

List<int> soapRequest(
  String service,
  String action,
  Map<String, String> arguments,
) {
  final xml = XmlBuilder();
  xml.processing('xml', 'version="1.0" encoding="utf-8"');
  xml.element(
    's:Envelope',
    attributes: {
      'xmlns:s': 'http://schemas.xmlsoap.org/soap/envelope/',
      's:encodingStyle': 'http://schemas.xmlsoap.org/soap/encoding/',
    },
    nest: () => xml.element(
      's:Body',
      nest: () => xml.element(
        'u:$action',
        attributes: {'xmlns:u': service},
        nest: () {
          for (final MapEntry(:key, :value) in arguments.entries) {
            xml.element(key, nest: value);
          }
        },
      ),
    ),
  );
  return utf8.encode(xml.buildDocument().toXmlString());
}

/// The description of the file that many TVs insist on. Without a [title] it
/// is called "PORTA": the file's own name is never used.
String metadata(
  Uri file, {
  required String type,
  required int length,
  String? title,
}) {
  final kind = type.startsWith('audio/')
      ? 'object.item.audioItem.musicTrack'
      : type.startsWith('image/')
      ? 'object.item.imageItem.photo'
      : 'object.item.videoItem';
  final xml = XmlBuilder();
  xml.element(
    'DIDL-Lite',
    attributes: {
      'xmlns': 'urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/',
      'xmlns:dc': 'http://purl.org/dc/elements/1.1/',
      'xmlns:upnp': 'urn:schemas-upnp-org:metadata-1-0/upnp/',
    },
    nest: () => xml.element(
      'item',
      attributes: {'id': '0', 'parentID': '-1', 'restricted': '1'},
      nest: () {
        xml
          ..element('dc:title', nest: title ?? 'PORTA')
          ..element('upnp:class', nest: kind)
          ..element(
            'res',
            attributes: {
              'protocolInfo': 'http-get:*:$type:DLNA.ORG_OP=01;DLNA.ORG_CI=0',
              'size': '$length',
            },
            nest: '$file',
          );
      },
    ),
  );
  return xml.buildDocument().toXmlString();
}

XmlDocument _document(String text) {
  try {
    return XmlDocument.parse(text);
  } on XmlException {
    throw const OnlineFailure(OnlineProblem.badData);
  }
}

Iterable<XmlElement> _named(XmlNode node, String name) =>
    node.descendants.whereType<XmlElement>().where((e) => e.name.local == name);

String? _textOf(XmlNode node, String name) =>
    _named(node, name).firstOrNull?.innerText.trim();

/// The TV a device description at [at] stands for, or null when it cannot be
/// told what to play on that same device.
Renderer? parseRenderer(String text, Uri at) {
  final XmlDocument document;
  try {
    document = _document(text);
  } on OnlineFailure {
    return null;
  }
  final base = Uri.tryParse(_textOf(document, 'URLBase') ?? '');
  Uri? controlOf(String kind) {
    for (final service in _named(document, 'service')) {
      final type = _textOf(service, 'serviceType') ?? '';
      if (!type.startsWith('urn:schemas-upnp-org:service:$kind:')) continue;
      final parsed = Uri.tryParse(_textOf(service, 'controlURL') ?? '');
      if (parsed == null || '$parsed'.isEmpty) continue;
      final control = (base != null && base.hasScheme ? base : at).resolveUri(
        parsed,
      );
      if (control.scheme != 'http' || control.host != at.host) continue;
      return control;
    }
    return null;
  }

  final control = controlOf('AVTransport');
  if (control == null) return null;
  final name = _textOf(document, 'friendlyName') ?? '';
  return Renderer(
    name: name.isEmpty ? at.host : name.substring(0, name.length.clamp(0, 100)),
    control: control,
    connection: controlOf('ConnectionManager'),
  );
}

/// Whether the TV's own list of what it plays has [type]; null when the list
/// is missing or empty.
bool? parseAccepts(String answer, String type) {
  final sink = _textOf(_document(answer), 'Sink') ?? '';
  if (sink.isEmpty) return null;
  final wanted = type.toLowerCase();
  final major = wanted.split('/').first;
  for (final entry in sink.split(',')) {
    final parts = entry.split(':');
    if (parts.length < 3 || parts.first.trim() != 'http-get') continue;
    final offered = parts[2].trim().toLowerCase();
    if (offered == wanted || offered == '*' || offered == '$major/*') {
      return true;
    }
  }
  return false;
}

RendererState parseState(String answer) =>
    switch (_textOf(_document(answer), 'CurrentTransportState')) {
      'PLAYING' => RendererState.playing,
      'PAUSED_PLAYBACK' => RendererState.paused,
      'STOPPED' || 'NO_MEDIA_PRESENT' => RendererState.stopped,
      'TRANSITIONING' => RendererState.busy,
      _ => RendererState.unknown,
    };

({Duration? at, Duration? length}) parsePosition(String answer) {
  final document = _document(answer);
  return (
    at: parseUpnpTime(_textOf(document, 'RelTime')),
    length: parseUpnpTime(_textOf(document, 'TrackDuration')),
  );
}

/// "0:03:25" or "0:03:25.500"; null for `NOT_IMPLEMENTED` and the like.
Duration? parseUpnpTime(String? text) {
  final match = RegExp(r'^(\d{1,3}):(\d\d):(\d\d)(\.\d+)?$')
      .firstMatch(text ?? '');
  if (match == null) return null;
  return Duration(
    hours: int.parse(match[1]!),
    minutes: int.parse(match[2]!),
    seconds: int.parse(match[3]!),
  );
}

String upnpTime(Duration time) {
  String two(int value) => '$value'.padLeft(2, '0');
  final seconds = time.inSeconds < 0 ? 0 : time.inSeconds;
  return '${seconds ~/ 3600}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
}
