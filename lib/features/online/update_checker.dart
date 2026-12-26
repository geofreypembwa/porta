import 'dart:convert';

import '../updates/release_asset.dart';
import 'network_gateway.dart';
import 'online_feature.dart';
import 'online_store.dart';

/// A release number such as `1.2.3`, read from a tag such as `v1.2.3`.
class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion(this.major, this.minor, this.patch, {this.preRelease});

  final int major;
  final int minor;
  final int patch;

  /// The part after `-`, such as `rc1`. A pre-release is older than the same
  /// number without one.
  final String? preRelease;

  static final _pattern = RegExp(
    r'^v?(\d{1,6})\.(\d{1,6})\.(\d{1,6})(?:-([0-9A-Za-z.]{1,32}))?(?:\+[0-9A-Za-z.]{1,32})?$',
  );

  static ReleaseVersion? tryParse(String text) {
    final match = _pattern.firstMatch(text.trim());
    if (match == null) return null;
    return ReleaseVersion(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      preRelease: match[4],
    );
  }

  @override
  int compareTo(ReleaseVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    if (preRelease == other.preRelease) return 0;
    if (preRelease == null) return 1;
    if (other.preRelease == null) return -1;
    return preRelease!.compareTo(other.preRelease!);
  }

  @override
  String toString() =>
      '$major.$minor.$patch${preRelease == null ? '' : '-$preRelease'}';
}

/// The outcome of an update check.
class UpdateInfo {
  const UpdateInfo({
    required this.current,
    this.latest,
    this.pageUrl,
    this.notes,
    this.assets = const [],
  });

  final ReleaseVersion current;

  /// The newest published release, or null when none has been published.
  final ReleaseVersion? latest;

  /// Where to read about and download the release. Always on github.com.
  final Uri? pageUrl;
  final String? notes;

  /// The release's update files.
  final List<ReleaseAsset> assets;

  bool get isNewer => latest != null && latest!.compareTo(current) > 0;
}

/// Asks GitHub for the latest published release of PORTA and compares it with
/// the running version. It only reads; it downloads and installs nothing.
class UpdateChecker {
  UpdateChecker({
    required this.gateway,
    required this.store,
    required this.currentVersion,
    required this.repository,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final NetworkGateway gateway;
  final OnlineStore store;
  final String currentVersion;

  /// `owner/name` of the public repository.
  final String repository;
  final DateTime Function() _clock;

  static const _staleAfter = Duration(hours: 24);

  /// Whether an automatic check is due: allowed, switched on and not done in
  /// the last day.
  bool get due {
    if (!store.allows(OnlineFeature.updates) || !store.autoCheck) return false;
    final last = store.lastCheck;
    return last == null || _clock().difference(last) >= _staleAfter;
  }

  Future<UpdateInfo> check() async {
    final current = ReleaseVersion.tryParse(currentVersion);
    if (current == null) throw const OnlineFailure(OnlineProblem.badData);
    final now = _clock();
    GatewayResponse response;
    try {
      response = await gateway.get(
        OnlineFeature.updates,
        Uri.https('api.github.com', '/repos/$repository/releases/latest'),
        sends: 'PORTA’s name and version number only',
        headers: const {'accept': 'application/vnd.github+json'},
      );
    } on OnlineFailure catch (failure) {
      if (failure.problem == OnlineProblem.http && failure.status == 404) {
        // The repository exists but has published no release yet.
        await store.recordUpdateCheck(at: now);
        return UpdateInfo(current: current);
      }
      rethrow;
    }
    final Object? data;
    try {
      data = jsonDecode(response.text);
    } on FormatException {
      throw const OnlineFailure(OnlineProblem.badData);
    }
    if (data is! Map<String, dynamic>) {
      throw const OnlineFailure(OnlineProblem.badData);
    }
    final tag = data['tag_name'];
    final latest = tag is String ? ReleaseVersion.tryParse(tag) : null;
    if (latest == null) throw const OnlineFailure(OnlineProblem.badData);
    final page = _releasePage(data['html_url']);
    final notes = data['body'];
    final listed = data['assets'];
    await store.recordUpdateCheck(
      at: now,
      latestVersion: '$latest',
      latestUrl: page,
    );
    return UpdateInfo(
      current: current,
      latest: latest,
      pageUrl: page,
      notes: notes is String && notes.trim().isNotEmpty
          ? (notes.length > 2000 ? notes.substring(0, 2000) : notes)
          : null,
      assets: [
        if (listed is List)
          for (final entry in listed.take(100))
            if (ReleaseAsset.tryParse(entry, repository) case final asset?)
              asset,
      ],
    );
  }

  /// The release page from GitHub's answer, only when it really is a page of
  /// this repository on github.com; otherwise the repository's releases page.
  Uri _releasePage(Object? value) {
    final fallback = Uri.https('github.com', '/$repository/releases/latest');
    if (value is! String || value.length > 300) return fallback;
    final uri = Uri.tryParse(value);
    final ok =
        uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'github.com' &&
        uri.userInfo.isEmpty &&
        !uri.hasPort &&
        uri.path.toLowerCase().startsWith(
          '/${repository.toLowerCase()}/releases',
        );
    return ok ? uri : fallback;
  }
}
