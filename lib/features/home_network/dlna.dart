import 'dart:convert';

import 'package:xml/xml.dart';

import '../online/home_gate.dart';
import '../online/network_gateway.dart';

/// A DLNA/UPnP media server that answered a search.
class MediaServer {
  const MediaServer({required this.name, required this.control});

  final String name;

  /// Where its folders are asked for, on the same device.
  final Uri control;
}

enum MediaEntryKind { folder, video, audio, image, other }

/// A folder or a file on a media server.
class MediaEntry {
  const MediaEntry({
    required this.kind,
    required this.title,
    this.id = '',
    this.url,
    this.size,
    this.length,
  });

  final MediaEntryKind kind;
  final String title;

  /// A folder's name to the server, for asking what is in it.
  final String id;

  /// Where a file is.
  final Uri? url;
  final int? size;
  final Duration? length;
}

/// What a folder holds. [more] is true when the server has more than PORTA
/// lists.
typedef MediaListing = ({List<MediaEntry> entries, bool more});

const _mediaServer = 'urn:schemas-upnp-org:device:MediaServer:1';
const _directory = 'urn:schemas-upnp-org:service:ContentDirectory:1';

/// Lists media servers and their folders, read-only. Everything a server says
/// is untrusted: sizes are capped and an address that is not plain HTTP is
/// dropped. `HomeGate` refuses one on another device.
class DlnaClient {
  DlnaClient(this.gate);

  static const pageSize = 200;
  static const maxEntries = 2000;

  final HomeGate gate;

  /// The servers that answer on this network.
  Future<List<MediaServer>> find() async {
    final devices = await gate.search(_mediaServer);
    final servers = await Future.wait(devices.take(16).map(_describe));
    return servers.nonNulls.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<MediaServer?> _describe(HomeFind device) async {
    try {
      final response = await gate.describe(device);
      return parseDescription(response.text, device.description);
    } on OnlineFailure {
      return null;
    }
  }

  /// What is in the folder [id] of [server]; '0' is the top. The person must
  /// have chosen the server.
  Future<MediaListing> browse(MediaServer server, String id) async {
    final entries = <MediaEntry>[];
    var start = 0;
    var total = 0;
    do {
      final response = await gate.send(
        server.control,
        method: 'POST',
        headers: const {
          'content-type': 'text/xml; charset="utf-8"',
          'soapaction': '"$_directory#Browse"',
        },
        body: browseRequest(id, start, pageSize),
        sends: 'a folder listing request',
      );
      final page = parseListing(response.text, server.control);
      entries.addAll(page.entries);
      total = page.total;
      // A server that says nothing came back would be asked for ever.
      if (page.returned <= 0) break;
      start += page.returned;
    } while (start < total && entries.length < maxEntries);
    return (
      entries: entries.take(maxEntries).toList(),
      more: entries.length > maxEntries || start < total,
    );
  }
}

/// The request for [count] things of folder [id], from [start].
List<int> browseRequest(String id, int start, int count) {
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
        'u:Browse',
        attributes: {'xmlns:u': _directory},
        nest: () {
          for (final (name, value) in [
            ('ObjectID', id),
            ('BrowseFlag', 'BrowseDirectChildren'),
            ('Filter', '*'),
            ('StartingIndex', '$start'),
            ('RequestedCount', '$count'),
            ('SortCriteria', ''),
          ]) {
            xml.element(name, nest: value);
          }
        },
      ),
    ),
  );
  return utf8.encode(xml.buildDocument().toXmlString());
}

Iterable<XmlElement> _named(XmlNode node, String name) =>
    node.descendants.whereType<XmlElement>().where((e) => e.name.local == name);

String? _textOf(XmlNode node, String name) =>
    _named(node, name).firstOrNull?.innerText.trim();

String _clip(String text, int length) =>
    text.length <= length ? text : text.substring(0, length);

XmlDocument _document(String text) {
  try {
    return XmlDocument.parse(text);
  } on XmlException {
    throw const OnlineFailure(OnlineProblem.badData);
  }
}

/// The media server a device description at [at] stands for, or null when it
/// offers no folders on that same device.
MediaServer? parseDescription(String text, Uri at) {
  final XmlDocument document;
  try {
    document = _document(text);
  } on OnlineFailure {
    return null;
  }
  final base = Uri.tryParse(_textOf(document, 'URLBase') ?? '');
  for (final service in _named(document, 'service')) {
    final type = _textOf(service, 'serviceType') ?? '';
    if (!type.startsWith('urn:schemas-upnp-org:service:ContentDirectory:')) {
      continue;
    }
    final path = _textOf(service, 'controlURL');
    if (path == null || path.isEmpty) continue;
    final parsed = Uri.tryParse(path);
    if (parsed == null) continue;
    final control = (base != null && base.hasScheme ? base : at).resolveUri(
      parsed,
    );
    if (control.scheme != 'http' || control.host != at.host) continue;
    final name = _textOf(document, 'friendlyName') ?? '';
    return MediaServer(
      name: name.isEmpty ? at.host : _clip(name, 100),
      control: control,
    );
  }
  return null;
}

/// One page of a folder: its entries, how many the server says it sent and how
/// many the folder holds.
({List<MediaEntry> entries, int returned, int total}) parseListing(
  String text,
  Uri server,
) {
  final answer = _document(text);
  final result = _textOf(answer, 'Result');
  if (result == null) throw const OnlineFailure(OnlineProblem.badData);
  final entries = <MediaEntry>[];
  var seen = 0;
  if (result.isNotEmpty) {
    final didl = _document(result);
    for (final element in didl.rootElement.childElements) {
      final folder = element.name.local == 'container';
      if (!folder && element.name.local != 'item') continue;
      seen++;
      if (entries.length >= DlnaClient.maxEntries) continue;
      final title = _clip(_textOf(element, 'title') ?? '', 200);
      if (title.isEmpty) continue;
      if (folder) {
        final id = element.getAttribute('id');
        if (id == null || id.length > 1000) continue;
        entries.add(
          MediaEntry(kind: MediaEntryKind.folder, title: title, id: id),
        );
      } else {
        final entry = _file(element, title, server);
        if (entry != null) entries.add(entry);
      }
    }
  }
  final returned = int.tryParse(_textOf(answer, 'NumberReturned') ?? '');
  final total = int.tryParse(_textOf(answer, 'TotalMatches') ?? '');
  // Never step further than what actually arrived.
  final count = returned == null || returned > seen ? seen : returned;
  return (entries: entries, returned: count, total: total ?? count);
}

MediaEntry? _file(XmlElement item, String title, Uri server) {
  for (final resource in _named(item, 'res')) {
    // protocolInfo is "http-get:*:video/mp4:*".
    final info = (resource.getAttribute('protocolInfo') ?? '').split(':');
    if (info.length < 3 || info.first != 'http-get') continue;
    final address = resource.innerText.trim();
    if (address.length > 2000) continue;
    final parsed = Uri.tryParse(address);
    if (parsed == null) continue;
    final url = server.resolveUri(parsed);
    if (url.scheme != 'http' || url.userInfo.isNotEmpty) continue;
    final type = info[2].toLowerCase();
    final group = _textOf(item, 'class') ?? '';
    return MediaEntry(
      kind: type.startsWith('video/') || group.contains('videoItem')
          ? MediaEntryKind.video
          : type.startsWith('audio/') || group.contains('audioItem')
          ? MediaEntryKind.audio
          : type.startsWith('image/') || group.contains('imageItem')
          ? MediaEntryKind.image
          : MediaEntryKind.other,
      title: title,
      url: url,
      size: int.tryParse(resource.getAttribute('size') ?? ''),
      length: _length(resource.getAttribute('duration')),
    );
  }
  return null;
}

/// "0:03:25.000" as a duration.
Duration? _length(String? text) {
  final match = RegExp(r'^(\d{1,4}):(\d\d):(\d\d)').firstMatch(text ?? '');
  if (match == null) return null;
  return Duration(
    hours: int.parse(match[1]!),
    minutes: int.parse(match[2]!),
    seconds: int.parse(match[3]!),
  );
}
