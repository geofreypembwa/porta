/// Contacts (vCard) and events (iCalendar) read into cards. Pictures, sounds
/// and alarms in them are left out; nothing is dialled, sent or added.
library;

import 'dart:convert';

import '../../../shared/file_labels.dart';

class InfoCard {
  const InfoCard(this.title, this.fields);

  final String title;

  /// A label and its value, such as ("Phone · work", "+255 …").
  final List<(String, String)> fields;
}

const _cardLimit = 5000;
const _fieldLimit = 60;
const _valueLimit = 2000;

class _Line {
  const _Line(this.name, this.params, this.value);

  /// Upper case, without a group such as `item1.`.
  final String name;

  /// Upper case, each as written: `TYPE=HOME`, or `HOME` in old cards.
  final List<String> params;

  final String value;

  String? param(String key) {
    for (final param in params) {
      if (param.startsWith('$key=')) return param.substring(key.length + 1);
    }
    return null;
  }

  bool get quotedPrintable => params.any((p) => p.endsWith('QUOTED-PRINTABLE'));
}

/// The lines of a vCard or iCalendar, with folded ones joined.
Iterable<_Line> _lines(String source) sync* {
  final raw = source.split('\n');
  var i = 0;
  while (i < raw.length) {
    final buffer = StringBuffer(raw[i++].trimRight());
    while (i < raw.length &&
        (raw[i].startsWith(' ') || raw[i].startsWith('\t'))) {
      buffer.write(raw[i++].substring(1).trimRight());
      if (buffer.length > 1 << 20) break;
    }
    var line = buffer.toString();
    // Old quoted-printable values go on after a closing "=".
    if (line.toUpperCase().contains('QUOTED-PRINTABLE')) {
      while (line.endsWith('=') && i < raw.length && line.length < 1 << 20) {
        line = line.substring(0, line.length - 1) + raw[i++].trimRight();
      }
    }
    var quoted = false;
    var colon = -1;
    for (var at = 0; at < line.length; at++) {
      if (line[at] == '"') quoted = !quoted;
      if (line[at] == ':' && !quoted) {
        colon = at;
        break;
      }
    }
    if (colon <= 0) continue;
    final parts = line.substring(0, colon).split(';');
    var name = parts.first.toUpperCase();
    name = name.substring(name.lastIndexOf('.') + 1);
    yield _Line(name, [
      for (final part in parts.skip(1)) part.toUpperCase(),
    ], line.substring(colon + 1));
  }
}

String _decoded(_Line line) {
  if (!line.quotedPrintable) return line.value;
  final bytes = <int>[];
  final value = line.value;
  for (var i = 0; i < value.length; i++) {
    if (value[i] == '=' && i + 2 < value.length) {
      final byte = int.tryParse(value.substring(i + 1, i + 3), radix: 16);
      if (byte != null) {
        bytes.add(byte);
        i += 2;
        continue;
      }
    }
    bytes.addAll(utf8.encode(value[i]));
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// The parts of [value] between unescaped semicolons, without the escapes.
List<String> _parts(String value) {
  final parts = <String>[];
  final part = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    if (value[i] == r'\' && i + 1 < value.length) {
      final next = value[++i];
      part.write(next == 'n' || next == 'N' ? '\n' : next);
    } else if (value[i] == ';') {
      parts.add(part.toString().trim());
      part.clear();
    } else {
      part.write(value[i]);
    }
  }
  parts.add(part.toString().trim());
  return parts;
}

String _plain(String value) => _parts(value).join(';');

String _clip(String value) =>
    value.length > _valueLimit ? '${value.substring(0, _valueLimit)}…' : value;

const _kinds = {'HOME': 'home', 'WORK': 'work', 'CELL': 'mobile', 'FAX': 'fax'};

String _labelled(String label, _Line line) {
  for (final MapEntry(:key, :value) in _kinds.entries) {
    if (line.params.any((p) => p.contains(key))) return '$label · $value';
  }
  return label;
}

List<InfoCard> parseContacts(String source) {
  final cards = <InfoCard>[];
  var fields = <(String, String)>[];
  String? full;
  String? built;
  var inside = false;
  for (final line in _lines(source)) {
    final what = line.value.trim().toUpperCase();
    if (line.name == 'BEGIN' && what == 'VCARD') {
      inside = true;
      fields = [];
      full = null;
      built = null;
      continue;
    }
    if (!inside) continue;
    if (line.name == 'END' && what == 'VCARD') {
      inside = false;
      final org = fields.where((f) => f.$1 == 'Organization').firstOrNull;
      cards.add(
        InfoCard(
          full ?? built ?? org?.$2 ?? fields.firstOrNull?.$2 ?? 'Contact',
          fields,
        ),
      );
      if (cards.length >= _cardLimit) break;
      continue;
    }
    if (fields.length >= _fieldLimit) continue;
    final value = _decoded(line);
    void add(String label, String text) {
      if (text.trim().isNotEmpty) fields.add((label, _clip(text.trim())));
    }

    switch (line.name) {
      case 'FN':
        final name = _plain(value).trim();
        if (name.isNotEmpty) full = _clip(name);
      case 'N':
        // Family; given; middle; before; after.
        final p = _parts(value);
        String at(int i) => i < p.length ? p[i] : '';
        final name = [
          at(3),
          at(1),
          at(2),
          at(0),
          at(4),
        ].where((s) => s.isNotEmpty).join(' ');
        if (name.isNotEmpty) built = _clip(name);
      case 'TEL':
        add(_labelled('Phone', line), value.replaceFirst('tel:', ''));
      case 'EMAIL':
        add(_labelled('Email', line), _plain(value));
      case 'ADR':
        add(
          _labelled('Address', line),
          _parts(value).where((s) => s.isNotEmpty).join(', '),
        );
      case 'ORG':
        add(
          'Organization',
          _parts(value).where((s) => s.isNotEmpty).join(', '),
        );
      case 'TITLE':
        add('Title', _plain(value));
      case 'URL':
        add('Web', _plain(value));
      case 'BDAY':
        add('Birthday', _when(line)?.label ?? value);
      case 'NOTE':
        add('Note', _plain(value));
    }
  }
  return cards;
}

class _When {
  const _When(this.date, {required this.allDay, this.zone});

  final DateTime date;
  final bool allDay;

  /// A named zone the time is given in; PORTA has no table of zones, so the
  /// time is shown as written beside its name.
  final String? zone;

  String get label => allDay
      ? dateLabel(date)
      : '${dateTimeLabel(date)}${zone == null ? '' : ' ($zone)'}';
}

final _stamp = RegExp(
  r'^(\d{4})-?(\d{2})-?(\d{2})(?:T(\d{2}):?(\d{2}):?(\d{2})?(Z)?)?$',
);

_When? _when(_Line line) {
  final match = _stamp.firstMatch(line.value.trim().toUpperCase());
  if (match == null) return null;
  int at(int group) => int.parse(match[group] ?? '0');
  final month = at(2);
  if (month < 1 || month > 12 || at(3) < 1 || at(3) > 31) return null;
  if (match[4] == null) {
    return _When(DateTime(at(1), month, at(3)), allDay: true);
  }
  if (match[7] != null) {
    return _When(
      DateTime.utc(at(1), month, at(3), at(4), at(5)).toLocal(),
      allDay: false,
    );
  }
  return _When(
    DateTime(at(1), month, at(3), at(4), at(5)),
    allDay: false,
    zone: line.param('TZID')?.replaceAll('"', ''),
  );
}

const _repeats = {
  'DAILY': 'Every day',
  'WEEKLY': 'Every week',
  'MONTHLY': 'Every month',
  'YEARLY': 'Every year',
};

List<InfoCard> parseCalendar(String source) {
  final cards = <InfoCard>[];
  Map<String, _Line>? event;
  var alarm = 0;
  for (final line in _lines(source)) {
    final what = line.value.trim().toUpperCase();
    final isEvent = const {'VEVENT', 'VTODO', 'VJOURNAL'}.contains(what);
    if (line.name == 'BEGIN') {
      if (isEvent) event = {};
      if (what == 'VALARM') alarm++;
      continue;
    }
    if (line.name == 'END') {
      if (what == 'VALARM' && alarm > 0) alarm--;
      if (isEvent && event != null) {
        cards.add(_eventCard(event));
        event = null;
        if (cards.length >= _cardLimit) break;
      }
      continue;
    }
    if (event != null && alarm == 0 && event.length < _fieldLimit) {
      event.putIfAbsent(line.name, () => line);
    }
  }
  return cards;
}

InfoCard _eventCard(Map<String, _Line> event) {
  final fields = <(String, String)>[];
  void add(String label, String? text) {
    if (text != null && text.trim().isNotEmpty) {
      fields.add((label, _clip(text.trim())));
    }
  }

  String? text(String name) {
    final line = event[name];
    return line == null ? null : _plain(_decoded(line));
  }

  final startLine = event['DTSTART'];
  final endLine = event['DTEND'];
  final start = startLine == null ? null : _when(startLine);
  var end = endLine == null ? null : _when(endLine);
  // A whole-day event ends on the morning after its last day.
  if (end != null && end.allDay && start != null) {
    final last = DateTime(end.date.year, end.date.month, end.date.day - 1);
    end = last.isAfter(start.date) ? _When(last, allDay: true) : null;
  }
  add('Starts', start?.label ?? startLine?.value);
  add('Ends', end?.label);
  final due = event['DUE'];
  if (due != null) add('Due', _when(due)?.label ?? due.value);
  final rule = event['RRULE']?.value.toUpperCase();
  if (rule != null) {
    final every = RegExp(r'FREQ=([A-Z]+)').firstMatch(rule)?[1];
    add('Repeats', _repeats[every] ?? 'Yes');
  }
  add('Place', text('LOCATION'));
  add('Details', text('DESCRIPTION'));
  add('Web', text('URL'));
  add('Status', text('STATUS')?.toLowerCase());
  final title = text('SUMMARY');
  return InfoCard(
    title == null || title.isEmpty ? 'Untitled' : _clip(title),
    fields,
  );
}
