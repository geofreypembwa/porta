import 'dart:convert';

import 'fake_home.dart';

String description({String control = '/ctl/ContentDir'}) =>
    '<?xml version="1.0"?>'
    '<root xmlns="urn:schemas-upnp-org:device-1-0"><device>'
    '<friendlyName>Attic NAS</friendlyName><serviceList>'
    '<service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1'
    '</serviceType><controlURL>/ctl/ConnMgr</controlURL></service>'
    '<service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1'
    '</serviceType><controlURL>$control</controlURL></service>'
    '</serviceList></device></root>';

/// A Browse answer holding [didl], escaped as servers send it.
String browseAnswer(String didl, {required int returned, required int total}) {
  final result = const HtmlEscape(HtmlEscapeMode.element).convert(
    '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">$didl</DIDL-Lite>',
  );
  return '<?xml version="1.0"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
      '<s:Body><u:BrowseResponse '
      'xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">'
      '<Result>$result</Result><NumberReturned>$returned</NumberReturned>'
      '<TotalMatches>$total</TotalMatches></u:BrowseResponse></s:Body>'
      '</s:Envelope>';
}

/// A home network with one media server on it. The top folder holds one folder
/// and one file of each kind; the folder is empty.
FakeHome mediaServerHome() => FakeHome()
  ..replies = [
    reply(
      '192.168.1.20',
      'HTTP/1.1 200 OK\r\nLOCATION: http://192.168.1.20:8200/desc.xml\r\n\r\n',
    ),
  ]
  ..answer = (request) {
    if (request.uri.path == '/desc.xml') return homeAnswer(description());
    if (request.method == 'GET') return homeAnswer('picture bytes');
    final top = utf8.decode(request.body!).contains('<ObjectID>0<');
    return homeAnswer(
      browseAnswer(
        top
            ? '<container id="64"><dc:title>Films</dc:title></container>'
                  '<item id="1"><dc:title>Beach</dc:title>'
                  '<res protocolInfo="http-get:*:video/mp4:*" '
                  'duration="0:03:25">http://192.168.1.20:8200/1.mp4</res>'
                  '</item>'
                  '<item id="3"><dc:title>Photo</dc:title>'
                  '<res protocolInfo="http-get:*:image/jpeg:*">/3.jpg</res>'
                  '</item>'
            : '',
        returned: top ? 3 : 0,
        total: top ? 3 : 0,
      ),
    );
  };
