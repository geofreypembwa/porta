import 'dart:io';

/// Whether [address] belongs to a home network: a private or link-local
/// address. The device itself, the internet, multicast and the shared range
/// that mobile providers use (100.64/10) are not.
bool isHomeAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 169 && b[1] == 254);
  }
  if (address.type != InternetAddressType.IPv6) return false;
  // An IPv4 address written as IPv6 (::ffff:a.b.c.d) is judged as IPv4.
  if (b.take(10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff) {
    return isHomeAddress(
      InternetAddress.fromRawAddress(b.sublist(12), type: .IPv4),
    );
  }
  // Unique local (fc00::/7) and link-local (fe80::/10).
  return (b[0] & 0xfe) == 0xfc || (b[0] == 0xfe && (b[1] & 0xc0) == 0x80);
}

/// Whether a network interface of this name is Wi-Fi or a cable, and so can
/// lead to a home network. Mobile data and VPN interfaces cannot.
bool isHomeInterface(String name) =>
    RegExp(r'^(wlan|swlan|ap|eth|en|wl|Wi-Fi|Ethernet)').hasMatch(name);
