/// Addresses PORTA opens when a person types one (ADR-021). Anything else,
/// above all a file on this device, is refused.
const streamSchemes = ['http', 'https', 'rtsp', 'rtmp', 'rtmps', 'srt'];

/// The address in [typed], when it is one PORTA opens; otherwise null.
Uri? streamAddress(String typed) {
  final text = typed.trim();
  if (text.length > 2048 || text.contains(_unusable)) return null;
  final address = Uri.tryParse(text);
  if (address == null ||
      !streamSchemes.contains(address.scheme) ||
      address.host.isEmpty) {
    return null;
  }
  return address;
}

final _unusable = RegExp(r'[\s\x00-\x1f\x7f]');
