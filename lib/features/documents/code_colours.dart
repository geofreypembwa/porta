import 'package:material_ui/material_ui.dart';

import 'document_content.dart';

/// The text viewer's colour for a kind of token. Fixed rather than taken from
/// the colour scheme, whose accents are too close together to tell kinds
/// apart. Each one meets WCAG AA (4.5:1) on the BRISK surfaces.
Color codeColour(TokenKind kind, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return Color(switch (kind) {
    TokenKind.string => dark ? 0xFFA8D977 : 0xFF2E6B1F,
    TokenKind.number => dark ? 0xFFFFA657 : 0xFF974700,
    TokenKind.keyword => dark ? 0xFFFF85B3 : 0xFFA3145C,
    TokenKind.comment => dark ? 0xFF929DAB : 0xFF5C636E,
    TokenKind.markup => dark ? 0xFFFF8577 : 0xFFA8261B,
    TokenKind.type => dark ? 0xFF55D6CB : 0xFF00696B,
    TokenKind.function => dark ? 0xFF7CB7FF : 0xFF1D55B5,
    TokenKind.key => dark ? 0xFFC6A5FF : 0xFF6A3BB5,
    TokenKind.heading => dark ? 0xFFFFD85C : 0xFF765600,
  });
}
