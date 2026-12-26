import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/data/json_file.dart';
import 'online_feature.dart';

/// One line of the network activity list: what PORTA asked, of whom, and how
/// it went. It records what kind of data was sent, never the data itself.
class OnlineActivity {
  const OnlineActivity({
    required this.at,
    required this.feature,
    required this.host,
    required this.sent,
    required this.ok,
    this.problem,
  });

  final DateTime at;
  final OnlineFeature feature;
  final String host;
  final String sent;
  final bool ok;
  final String? problem;

  Map<String, Object?> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'feature': feature.name,
    'host': host,
    'sent': sent,
    'ok': ok,
    'problem': problem,
  };

  static OnlineActivity? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final at = value['at'];
    final feature = OnlineFeature.values.asNameMap()[value['feature']];
    final host = value['host'];
    final sent = value['sent'];
    if (at is! int || feature == null || host is! String || sent is! String) {
      return null;
    }
    if (host.length > 100 || sent.length > 160) return null;
    final problem = value['problem'];
    return OnlineActivity(
      at: DateTime.fromMillisecondsSinceEpoch(at),
      feature: feature,
      host: host,
      sent: sent,
      ok: value['ok'] == true,
      problem: problem is String && problem.length <= 160 ? problem : null,
    );
  }
}

/// What the user allowed online, and what PORTA remembers from online work.
///
/// Everything starts off. [allows] is the one question every online feature
/// asks before it goes near the network.
class OnlineStore extends ChangeNotifier {
  OnlineStore({this._file});

  factory OnlineStore.persistent() => OnlineStore(
    file: JsonFile(() async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve('porta-online-v1.json'));
    }, maxBytes: 256 << 10),
  );

  static const maxActivity = 100;

  final JsonFile? _file;
  bool _disposed = false;
  bool storageFailed = false;

  bool _asked = false;
  bool _enabled = false;
  bool _autoCheck = false;
  final _features = <OnlineFeature, bool>{};
  int? _lastCheck;
  String? _tmdbKey;
  String? _latestVersion;
  String? _latestUrl;
  final _activity = <OnlineActivity>[];

  /// Whether the user has been asked, once, on first launch.
  bool get asked => _asked;

  /// The master switch. Off until the user turns it on.
  bool get enabled => _enabled;

  /// Whether this feature is switched on. Every one starts off, so the master
  /// switch alone sends nothing.
  bool featureOn(OnlineFeature feature) => _features[feature] ?? false;

  /// The viewer's own TMDB "API Read Access Token", kept only in this file.
  /// It is never put in the activity list, a log or an address.
  String? get tmdbKey => _tmdbKey;

  /// Whether [feature] may use the network right now.
  bool allows(OnlineFeature feature) => _enabled && featureOn(feature);

  bool get autoCheck => _autoCheck;
  DateTime? get lastCheck => _lastCheck == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(_lastCheck!);

  /// The newest release tag seen by the last update check, or null when none
  /// was published or no check has run.
  String? get latestVersion => _latestVersion;
  Uri? get latestUrl => _latestUrl == null ? null : Uri.tryParse(_latestUrl!);
  List<OnlineActivity> get activity => List.unmodifiable(_activity);

  Future<void> load() async {
    try {
      final data = await _file?.read() ?? const <String, dynamic>{};
      _asked = data['asked'] == true;
      _enabled = data['enabled'] == true;
      _autoCheck = data['autoCheck'] == true;
      if (data['features'] case final Map<String, dynamic> features) {
        for (final feature in OnlineFeature.values) {
          if (features[feature.name] case final bool on) {
            _features[feature] = on;
          }
        }
      }
      if (data.isNotEmpty && data['version'] != _version) _keepEarlier(data);
      if (data['lastCheck'] case final int stamp) _lastCheck = stamp;
      if (data['tmdbKey'] case final String key when isTmdbKey(key)) {
        _tmdbKey = key;
      }
      if (data['latestVersion'] case final String version
          when version.length <= 64) {
        _latestVersion = version;
      }
      if (data['latestUrl'] case final String url when url.length <= 300) {
        _latestUrl = url;
      }
      if (data['activity'] case final List<dynamic> entries) {
        for (final entry in entries.take(maxActivity)) {
          final decoded = OnlineActivity.decode(entry);
          if (decoded != null) _activity.add(decoded);
        }
      }
    } on Exception {
      // Damaged data: stay off. The file is left alone until something saves.
      storageFailed = true;
    }
    _notify();
  }

  /// Up to 0.0.1 the update check, its daily run and lyrics started on with
  /// the master switch. Someone who had that switch on keeps what was running;
  /// for anyone else nothing was, and nothing starts.
  void _keepEarlier(Map<String, dynamic> data) {
    if (!_enabled) {
      // The saved value was only the old default.
      _autoCheck = false;
      return;
    }
    _autoCheck = data['autoCheck'] != false;
    _features.putIfAbsent(OnlineFeature.updates, () => true);
    _features.putIfAbsent(OnlineFeature.lyrics, () => true);
  }

  /// Records the answer to the first-launch question.
  Future<void> answer({required bool enabled}) {
    _asked = true;
    _enabled = enabled;
    return _save();
  }

  Future<void> setEnabled(bool value) {
    _asked = true;
    _enabled = value;
    return _save();
  }

  Future<void> setFeature(OnlineFeature feature, bool value) {
    _features[feature] = value;
    return _save();
  }

  /// Printable characters only, so it cannot break out of a request header.
  static bool isTmdbKey(String key) =>
      RegExp(r'^[A-Za-z0-9._-]{16,600}$').hasMatch(key);

  /// Keeps [key], or forgets it when null. A key that is not one is refused.
  Future<bool> setTmdbKey(String? key) async {
    if (key != null && !isTmdbKey(key)) return false;
    _tmdbKey = key;
    await _save();
    return true;
  }

  Future<void> setAutoCheck(bool value) {
    _autoCheck = value;
    return _save();
  }

  /// Remembers the result of an update check so Settings can show it again
  /// without going online.
  Future<void> recordUpdateCheck({
    required DateTime at,
    String? latestVersion,
    Uri? latestUrl,
  }) {
    _lastCheck = at.millisecondsSinceEpoch;
    _latestVersion = latestVersion;
    _latestUrl = latestUrl?.toString();
    return _save();
  }

  Future<void> addActivity(OnlineActivity entry) {
    _activity.insert(0, entry);
    if (_activity.length > maxActivity) {
      _activity.removeRange(maxActivity, _activity.length);
    }
    return _save();
  }

  Future<void> clearActivity() {
    _activity.clear();
    return _save();
  }

  static const _version = 2;

  Map<String, Object?> _toJson() => {
    'version': _version,
    'asked': _asked,
    'enabled': _enabled,
    'autoCheck': _autoCheck,
    'features': {
      for (final MapEntry(:key, :value) in _features.entries) key.name: value,
    },
    'lastCheck': _lastCheck,
    'latestVersion': _latestVersion,
    'latestUrl': _latestUrl,
    'tmdbKey': ?_tmdbKey,
    'activity': [for (final entry in _activity) entry.toJson()],
  };

  Future<void> _save() async {
    _notify();
    final file = _file;
    if (file == null) return;
    try {
      await file.write(_toJson());
      if (storageFailed) {
        storageFailed = false;
        _notify();
      }
    } on Exception {
      storageFailed = true;
      _notify();
      rethrow;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
