/// One file of a GitHub release, as far as PORTA trusts it: a PORTA update
/// file of this repository with a size and a SHA-256 digest.
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.size,
    required this.sha256,
    required this.url,
  });

  final String name;
  final int size;

  /// 64 lower-case hex digits, as GitHub computed them when it was uploaded.
  final String sha256;
  final Uri url;

  static const maxSize = 400 << 20;
  static final _name = RegExp(r'^PORTA-[0-9A-Za-z._-]{1,80}\.(apk|patch)$');
  static final _digest = RegExp(r'^sha256:([0-9a-f]{64})$');

  /// Reads one entry of the release's `assets` list, or null when it is not
  /// a file PORTA may download.
  static ReleaseAsset? tryParse(Object? value, String repository) {
    if (value is! Map<String, dynamic>) return null;
    final name = value['name'];
    final size = value['size'];
    final digest = value['digest'];
    final address = value['browser_download_url'];
    if (name is! String || !_name.hasMatch(name)) return null;
    if (size is! int || size <= 0 || size > maxSize) return null;
    if (digest is! String || address is! String) return null;
    final hex = _digest.firstMatch(digest)?[1];
    final url = Uri.tryParse(address);
    if (hex == null || url == null) return null;
    final ours =
        url.scheme == 'https' &&
        url.host == 'github.com' &&
        url.userInfo.isEmpty &&
        !url.hasPort &&
        url.path.toLowerCase().startsWith(
          '/${repository.toLowerCase()}/releases/download/',
        );
    if (!ours) return null;
    return ReleaseAsset(name: name, size: size, sha256: hex, url: url);
  }
}
