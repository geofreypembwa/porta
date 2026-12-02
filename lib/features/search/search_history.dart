import 'package:flutter/foundation.dart';

/// Recent search words for the global search. Kept in memory for the session
/// only, so what someone looks for is never written to disk, and cleared from
/// Search itself or from Privacy & data.
class SearchHistory extends ChangeNotifier {
  static const maxEntries = 12;
  final _entries = <String>[];

  List<String> get entries => List.unmodifiable(_entries);

  /// Remembers [query], newest first, without duplicates ignoring case.
  void record(String query) {
    final text = query.trim();
    if (text.length < 2) return;
    _entries.removeWhere((item) => item.toLowerCase() == text.toLowerCase());
    _entries.insert(0, text.length > 80 ? text.substring(0, 80) : text);
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
    notifyListeners();
  }

  void remove(String query) {
    if (_entries.remove(query)) notifyListeners();
  }

  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
  }

  /// Earlier searches that start with, or contain, [text].
  List<String> suggestions(String text) {
    final lower = text.trim().toLowerCase();
    if (lower.isEmpty) return entries;
    final starts = _entries.where(
      (item) => item.toLowerCase().startsWith(lower),
    );
    final contains = _entries.where(
      (item) =>
          !item.toLowerCase().startsWith(lower) &&
          item.toLowerCase().contains(lower),
    );
    return [...starts, ...contains];
  }
}
