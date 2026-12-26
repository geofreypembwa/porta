import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/data/json_file.dart';

/// How Browse shows folders: the sort field and list or grid. One choice is
/// shared by every folder so it survives leaving and reopening the app. Only
/// these two settings are saved, never any folder or file name.
class BrowsePreferences extends ChangeNotifier {
  BrowsePreferences([this._file]);

  /// The instance the app uses. In memory until [attach] is called, so tests
  /// and previews never touch disk.
  static final shared = BrowsePreferences();

  static const sorts = ['name', 'type', 'newest', 'largest'];

  JsonFile? _file;
  String _sort = 'name';
  bool _descending = false;
  bool _grid = false;
  bool _listGrid = false;

  String get sort => _sort;
  bool get descending => _descending;

  /// Before the order could be turned around, these two ran biggest first.
  static bool _usual(String sort) => sort == 'newest' || sort == 'largest';
  bool get grid => _grid;

  /// Grid or list for lists of files, apart from folder browsing.
  bool get listGrid => _listGrid;

  /// Saves to PORTA's private storage and loads what was saved earlier.
  Future<void> attach() async {
    _file = JsonFile(() async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve('porta-browse-v1.json'));
    }, maxBytes: 4096);
    await load();
  }

  Future<void> load() async {
    try {
      final data = await _file?.read() ?? const <String, dynamic>{};
      final sort = data['sort'];
      _sort = sorts.contains(sort) ? sort as String : 'name';
      _descending = switch (data['descending']) {
        final bool saved => saved,
        _ => _usual(_sort),
      };
      _grid = data['grid'] == true;
      _listGrid = data['lists'] == true;
      notifyListeners();
    } on Object {
      // Damaged or unreadable settings fall back to the defaults.
    }
  }

  Future<void> update({
    String? sort,
    bool? descending,
    bool? grid,
    bool? listGrid,
  }) async {
    if (sort != null && sorts.contains(sort)) {
      _sort = sort;
      _descending = descending ?? _usual(sort);
    }
    if (grid != null) _grid = grid;
    if (listGrid != null) _listGrid = listGrid;
    notifyListeners();
    await _file?.write({
      'sort': _sort,
      'descending': _descending,
      'grid': _grid,
      'lists': _listGrid,
    });
  }

  Future<void> reset() => update(sort: 'name', grid: false, listGrid: false);
}
