/// Displays stored spreadsheet numbers the way their number format asks.
///
/// This covers the common Excel format codes: General, fixed decimals,
/// thousands separators, percentages, scientific notation, simple fractions,
/// currency and other literal text, dates, times and elapsed time. Colours
/// and conditions in brackets are ignored. Month and day names are English.
/// Built-in format 14 follows the device locale in Excel; PORTA shows it as
/// year-month-day so it is never ambiguous.
library;

import 'dart:math' as math;

const builtInFormats = <int, String>{
  0: 'General',
  1: '0',
  2: '0.00',
  3: '#,##0',
  4: '#,##0.00',
  9: '0%',
  10: '0.00%',
  11: '0.00E+00',
  12: '# ?/?',
  13: '# ??/??',
  14: 'yyyy-mm-dd',
  15: 'd-mmm-yy',
  16: 'd-mmm',
  17: 'mmm-yy',
  18: 'h:mm AM/PM',
  19: 'h:mm:ss AM/PM',
  20: 'h:mm',
  21: 'h:mm:ss',
  22: 'yyyy-mm-dd h:mm',
  37: '#,##0 ;(#,##0)',
  38: '#,##0 ;(#,##0)',
  39: '#,##0.00;(#,##0.00)',
  40: '#,##0.00;(#,##0.00)',
  45: 'mm:ss',
  46: '[h]:mm:ss',
  47: 'mm:ss.0',
  48: '##0.0E+0',
  49: '@',
};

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
const _dayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// Splits a format code into sections at unquoted semicolons.
List<String> _sections(String code) {
  final sections = <String>[];
  final current = StringBuffer();
  var quoted = false;
  var bracket = false;
  for (var i = 0; i < code.length; i++) {
    final char = code[i];
    if (char == '\\' && i + 1 < code.length && !quoted) {
      current
        ..write(char)
        ..write(code[++i]);
      continue;
    }
    if (char == '"') quoted = !quoted;
    if (!quoted && char == '[') bracket = true;
    if (!quoted && char == ']') bracket = false;
    if (char == ';' && !quoted && !bracket) {
      sections.add(current.toString());
      current.clear();
    } else {
      current.write(char);
    }
  }
  sections.add(current.toString());
  return sections;
}

/// Removes colour, condition and locale brackets, keeping currency symbols
/// such as `[$€-407]` and elapsed-time markers such as `[h]`.
String _stripBrackets(String section) =>
    section.replaceAllMapped(RegExp(r'\[([^\]]*)\]'), (match) {
      final inner = match[1]!;
      if (inner.startsWith(r'$')) {
        final dash = inner.indexOf('-');
        return '"${dash < 0 ? inner.substring(1) : inner.substring(1, dash)}"';
      }
      if (RegExp(r'^(h+|m+|s+)$', caseSensitive: false).hasMatch(inner)) {
        return '[$inner]';
      }
      return '';
    });

/// Removes quoted text and escaped characters, to inspect what is left.
String _bare(String section) => section
    .replaceAll(RegExp(r'"[^"]*"'), '')
    .replaceAll(RegExp(r'\\.'), '')
    .replaceAll(RegExp(r'_.'), '')
    .replaceAll(RegExp(r'\*.'), '');

bool isDateFormat(String code) {
  final section = _bare(_stripBrackets(_sections(code).first)).toLowerCase();
  if (section == 'general') return false;
  return RegExp(r'[ymdhs]').hasMatch(section.replaceAll(RegExp(r'e[+-]'), ''));
}

/// Formats [value] with [code]. [date1904] selects the workbook's date
/// system.
String formatNumber(double value, String code, {bool date1904 = false}) {
  if (value.isNaN || value.isInfinite) return '#NUM!';
  final trimmed = code.trim();
  if (trimmed.isEmpty || trimmed.toLowerCase() == 'general') {
    return formatGeneral(value);
  }
  final sections = _sections(trimmed);
  var section = sections.first;
  var magnitude = value;
  var sign = '';
  if (value < 0 && sections.length >= 2 && sections[1].isNotEmpty) {
    section = sections[1];
    magnitude = -value;
  } else if (value == 0 && sections.length >= 3) {
    section = sections[2];
  } else if (value < 0) {
    magnitude = -value;
    sign = '-';
  }
  section = _stripBrackets(section);
  final bare = _bare(section);
  if (bare.trim() == '@' || bare.trim().isEmpty && !section.contains('"')) {
    return sign + formatGeneral(magnitude);
  }
  if (bare.toLowerCase() == 'general') return sign + formatGeneral(magnitude);
  if (isDateFormat(section)) {
    return _formatDate(value, section, date1904: date1904);
  }
  return sign + _formatPlain(magnitude, section);
}

/// Excel's General format: up to 11 characters of significant digits, and
/// scientific notation for very large or very small numbers.
String formatGeneral(double value) {
  if (value == 0) return '0';
  final magnitude = value.abs();
  if (magnitude >= 1e11 || magnitude < 1e-9) {
    final text = value.toStringAsExponential(5);
    final parts = text.split('e');
    var mantissa = parts[0];
    if (mantissa.contains('.')) {
      mantissa = mantissa.replaceFirst(RegExp(r'\.?0+$'), '');
    }
    final exponent = int.parse(parts[1]);
    final sign = exponent < 0 ? '-' : '+';
    return '${mantissa}E$sign${exponent.abs().toString().padLeft(2, '0')}';
  }
  if (value == value.roundToDouble() && magnitude < 1e15) {
    return value.toInt().toString();
  }
  final integerDigits = magnitude < 1 ? 1 : magnitude.floor().toString().length;
  final decimals = math.max(0, 10 - integerDigits);
  var text = value.toStringAsFixed(decimals);
  if (text.contains('.')) text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  return text == '-0' ? '0' : text;
}

String _formatPlain(double value, String section) {
  final bare = _bare(section);
  if (RegExp(r'[0#?]\s*/\s*[0-9#?]').hasMatch(bare)) {
    return _formatFraction(value, bare.trim());
  }
  final prefix = StringBuffer();
  final suffix = StringBuffer();
  final pattern = StringBuffer();
  var percent = false;
  void literal(String text) => (pattern.isEmpty ? prefix : suffix).write(text);
  bool digitAt(int i) =>
      i >= 0 && i < section.length && '0#?'.contains(section[i]);
  for (var i = 0; i < section.length; i++) {
    final char = section[i];
    if (char == '"') {
      final end = section.indexOf('"', i + 1);
      literal(
        end < 0 ? section.substring(i + 1) : section.substring(i + 1, end),
      );
      i = end < 0 ? section.length : end;
    } else if (char == r'\' && i + 1 < section.length) {
      literal(section[++i]);
    } else if (char == '_' && i + 1 < section.length) {
      literal(' ');
      i++;
    } else if (char == '*' && i + 1 < section.length) {
      i++;
    } else if (char == '%') {
      percent = true;
      literal('%');
    } else if ('0#?'.contains(char)) {
      pattern.write(char);
    } else if ((char == '.' || char == ',') &&
        (digitAt(i - 1) ||
            digitAt(i + 1) ||
            pattern.toString().endsWith(','))) {
      pattern.write(char);
    } else if ((char == 'E' || char == 'e') &&
        pattern.isNotEmpty &&
        i + 1 < section.length &&
        (section[i + 1] == '+' || section[i + 1] == '-')) {
      pattern.write('E${section[++i]}');
    } else {
      literal(char);
    }
  }
  final number = percent ? value * 100 : value;
  return '$prefix${_formatDigits(number, pattern.toString())}$suffix';
}

String _formatDigits(double value, String pattern) {
  if (pattern.isEmpty) return '';
  final exponentAt = pattern.indexOf('E');
  if (exponentAt >= 0) {
    final mantissaPattern = pattern.substring(0, exponentAt);
    final exponentPattern = pattern.substring(exponentAt + 2);
    final decimals = mantissaPattern.contains('.')
        ? mantissaPattern
              .split('.')
              .last
              .replaceAll(RegExp(r'[^0#?]'), '')
              .length
        : 0;
    final integerDigits = math.max(
      1,
      mantissaPattern.split('.').first.replaceAll(RegExp(r'[^0#?]'), '').length,
    );
    final exponentWidth = math.max(1, exponentPattern.length);
    if (value == 0) {
      return '${0.toStringAsFixed(decimals)}E+${'0' * exponentWidth}';
    }
    var exponent = (math.log(value) / math.ln10).floor();
    // Engineering patterns (##0.0E+0) use multiples of the integer width.
    if (integerDigits > 1) exponent -= exponent % integerDigits;
    var text = (value / math.pow(10, exponent)).toStringAsFixed(decimals);
    if (double.parse(text) >= math.pow(10, integerDigits)) {
      exponent += integerDigits > 1 ? integerDigits : 1;
      text = (value / math.pow(10, exponent)).toStringAsFixed(decimals);
    }
    final sign = exponent < 0 ? '-' : '+';
    return '${text}E$sign${exponent.abs().toString().padLeft(exponentWidth, '0')}';
  }
  // Trailing commas scale by thousands.
  var scaled = value;
  var core = pattern;
  while (core.endsWith(',')) {
    scaled /= 1000;
    core = core.substring(0, core.length - 1);
  }
  final dot = core.indexOf('.');
  final integerPattern = dot < 0 ? core : core.substring(0, dot);
  final decimalPattern = dot < 0
      ? ''
      : core.substring(dot + 1).replaceAll(',', '');
  final grouping = integerPattern.contains(',');
  final minInteger = integerPattern.replaceAll(RegExp(r'[^0]'), '').length;
  final requiredDecimals = decimalPattern
      .replaceAll(RegExp(r'[^0]'), '')
      .length;
  final maxDecimals = decimalPattern.replaceAll(RegExp(r'[^0#?]'), '').length;
  final text = scaled.toStringAsFixed(maxDecimals);
  var integerPart = text.split('.').first;
  var decimalPart = text.contains('.') ? text.split('.').last : '';
  // Optional decimal places (#) drop trailing zeros.
  while (decimalPart.length > requiredDecimals && decimalPart.endsWith('0')) {
    decimalPart = decimalPart.substring(0, decimalPart.length - 1);
  }
  if (integerPart == '0' && minInteger == 0) integerPart = '';
  integerPart = integerPart.padLeft(minInteger, '0');
  if (grouping && integerPart.length > 3) {
    final buffer = StringBuffer();
    for (var i = 0; i < integerPart.length; i++) {
      if (i > 0 && (integerPart.length - i) % 3 == 0) buffer.write(',');
      buffer.write(integerPart[i]);
    }
    integerPart = buffer.toString();
  }
  return decimalPart.isEmpty ? integerPart : '$integerPart.$decimalPart';
}

String _formatFraction(double value, String pattern) {
  final parts = pattern.split('/');
  final denominatorDigits = math.max(
    1,
    parts.last.replaceAll(RegExp(r'[^0-9#?]'), '').length,
  );
  final fixed = int.tryParse(parts.last.replaceAll(RegExp(r'[^0-9]'), ''));
  final whole = pattern.trimLeft().contains(' ') ? value.floor() : 0;
  final fraction = value - whole;
  var bestNumerator = 0;
  var bestDenominator = 1;
  if (fixed != null &&
      fixed > 0 &&
      parts.last.replaceAll(RegExp(r'[0-9]'), '').trim().isEmpty) {
    bestDenominator = fixed;
    bestNumerator = (fraction * fixed).round();
  } else {
    // The format code is untrusted. Excel fraction placeholders use at most
    // three digits; capping avoids an enormous 10^digits search from a crafted
    // code such as `0/????????...`.
    final digits = denominatorDigits.clamp(1, 3);
    final limit = math.pow(10, digits).toInt() - 1;
    var bestError = double.infinity;
    for (var denominator = 1; denominator <= limit; denominator++) {
      final numerator = (fraction * denominator).round();
      final error = (fraction - numerator / denominator).abs();
      if (error < bestError - 1e-12) {
        bestError = error;
        bestNumerator = numerator;
        bestDenominator = denominator;
      }
    }
  }
  if (bestNumerator == 0) return whole == 0 ? '0' : '$whole';
  if (bestNumerator == bestDenominator) return '${whole + 1}';
  return whole == 0
      ? '$bestNumerator/$bestDenominator'
      : '$whole $bestNumerator/$bestDenominator';
}

/// The date and time for a serial number in the workbook's date system.
/// Excel's 1900 system counts the non-existent 29 February 1900; serial 60
/// is reported as null because it has no real date.
DateTime? serialToDate(double serial, {bool date1904 = false}) {
  if (serial < 0 || serial > 2958465) return null;
  var days = serial.floor();
  final seconds = ((serial - days) * 86400).round();
  DateTime base;
  if (date1904) {
    base = DateTime.utc(1904, 1, 1);
  } else {
    if (days == 60) return null;
    if (days < 60) days += 1;
    base = DateTime.utc(1899, 12, 30);
  }
  return base.add(Duration(days: days, seconds: seconds));
}

String _formatDate(double serial, String section, {required bool date1904}) {
  final date = serialToDate(serial, date1904: date1904);
  if (date == null) {
    return serial.floor() == 60 && !date1904 ? '1900-02-29' : '#######';
  }
  final totalSeconds = (serial * 86400).round();
  final tokens = <String>[];
  // Tokenize into runs of the same letter, quoted text and other characters.
  for (var i = 0; i < section.length;) {
    final char = section[i];
    if (char == '"') {
      final end = section.indexOf('"', i + 1);
      tokens.add(
        '"${end < 0 ? section.substring(i + 1) : section.substring(i + 1, end)}',
      );
      i = end < 0 ? section.length : end + 1;
      continue;
    }
    if (char == '\\' && i + 1 < section.length) {
      tokens.add('"${section[i + 1]}');
      i += 2;
      continue;
    }
    if (char == '[') {
      final end = section.indexOf(']', i);
      tokens.add(section.substring(i, end < 0 ? section.length : end + 1));
      i = end < 0 ? section.length : end + 1;
      continue;
    }
    if (section.startsWith(RegExp(r'AM/PM', caseSensitive: false), i)) {
      tokens.add('AM/PM');
      i += 5;
      continue;
    }
    if (section.startsWith(RegExp(r'A/P', caseSensitive: false), i)) {
      tokens.add('A/P');
      i += 3;
      continue;
    }
    final lower = char.toLowerCase();
    if ('ymdhs'.contains(lower)) {
      var end = i;
      while (end < section.length && section[end].toLowerCase() == lower) {
        end++;
      }
      tokens.add(section.substring(i, end).toLowerCase());
      i = end;
      continue;
    }
    if (char == '.' && i + 1 < section.length && section[i + 1] == '0') {
      var end = i + 1;
      while (end < section.length && section[end] == '0') {
        end++;
      }
      tokens.add(section.substring(i, end));
      i = end;
      continue;
    }
    if (char == '_' || char == '*') {
      i += 2;
      if (char == '_') tokens.add('" ');
      continue;
    }
    tokens.add('"$char');
    i++;
  }
  final twelveHour = tokens.any((t) => t == 'AM/PM' || t == 'A/P');
  final buffer = StringBuffer();
  for (var index = 0; index < tokens.length; index++) {
    final token = tokens[index];
    if (token.startsWith('"')) {
      buffer.write(token.substring(1));
      continue;
    }
    if (token.startsWith('[')) {
      final unit = token.substring(1, token.length - 1).toLowerCase();
      final width = unit.length;
      final value = switch (unit[0]) {
        'h' => totalSeconds ~/ 3600,
        'm' => totalSeconds ~/ 60,
        _ => totalSeconds,
      };
      buffer.write(value.toString().padLeft(width, '0'));
      continue;
    }
    if (token == 'AM/PM') {
      buffer.write(date.hour < 12 ? 'AM' : 'PM');
      continue;
    }
    if (token == 'A/P') {
      buffer.write(date.hour < 12 ? 'A' : 'P');
      continue;
    }
    if (token.startsWith('.')) {
      final digits = token.length - 1;
      final fraction = (serial * 86400) - (serial * 86400).floor();
      buffer.write(
        '.${(fraction * math.pow(10, digits)).round().toString().padLeft(digits, '0')}',
      );
      continue;
    }
    final kind = token[0];
    final width = token.length;
    switch (kind) {
      case 'y':
        buffer.write(
          width <= 2
              ? (date.year % 100).toString().padLeft(2, '0')
              : date.year.toString(),
        );
      case 'd':
        buffer.write(switch (width) {
          1 => '${date.day}',
          2 => date.day.toString().padLeft(2, '0'),
          3 => _dayNames[date.weekday - 1].substring(0, 3),
          _ => _dayNames[date.weekday - 1],
        });
      case 'h':
        final hour = twelveHour
            ? (date.hour % 12 == 0 ? 12 : date.hour % 12)
            : date.hour;
        buffer.write(width >= 2 ? hour.toString().padLeft(2, '0') : '$hour');
      case 's':
        buffer.write(
          width >= 2
              ? date.second.toString().padLeft(2, '0')
              : '${date.second}',
        );
      case 'm':
        // Minutes when next to hours or seconds, months otherwise.
        final previous = _previousUnit(tokens, index);
        final next = _nextUnit(tokens, index);
        final minutes =
            width <= 2 && (previous == 'h' || next == 's' || previous == '[');
        if (minutes) {
          buffer.write(
            width == 2
                ? date.minute.toString().padLeft(2, '0')
                : '${date.minute}',
          );
        } else {
          buffer.write(switch (width) {
            1 => '${date.month}',
            2 => date.month.toString().padLeft(2, '0'),
            3 => _monthNames[date.month - 1].substring(0, 3),
            5 => _monthNames[date.month - 1][0],
            _ => _monthNames[date.month - 1],
          });
        }
    }
  }
  return buffer.toString();
}

String? _previousUnit(List<String> tokens, int index) {
  for (var i = index - 1; i >= 0; i--) {
    final token = tokens[i];
    if (token.startsWith('"')) continue;
    if (token.startsWith('[')) return token[1].toLowerCase() == 'h' ? 'h' : '[';
    return token[0];
  }
  return null;
}

String? _nextUnit(List<String> tokens, int index) {
  for (var i = index + 1; i < tokens.length; i++) {
    final token = tokens[i];
    if (token.startsWith('"')) continue;
    if (token.startsWith('.')) return 's';
    return token[0];
  }
  return null;
}
