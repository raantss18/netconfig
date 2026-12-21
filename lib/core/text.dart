/// Text typed by the user or received from the network, made safe to show
/// and to store: no control or invisible formatting characters.
library;

/// Characters removed by [cleanUserText]: C0/C1 controls and DEL, soft
/// hyphen, combining grapheme joiner, Arabic letter mark, Hangul fillers,
/// Mongolian vowel separator, zero-width and direction marks (but not the
/// zero-width joiner U+200D, part of emoji sequences), embeddings
/// and overrides, word joiner and isolates, byte order mark, interlinear
/// annotation marks and tag characters (U+E0000-E007F, used to smuggle
/// hidden text). Tab, line feed and carriage return are handled separately.
final _invisible = RegExp(
  r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F\u00AD\u034F'
  r'\u061C\u115F\u1160\u180E\u200B\u200C\u200E\u200F\u202A-\u202E'
  r'\u2060-\u2069\u3164\uFEFF\uFFA0\uFFF9-\uFFFB\u{E0000}-\u{E007F}]',
  unicode: true,
);

/// Tab and Unicode space separators other than the plain space (no-break, en/em,
/// thin, narrow no-break, ideographic...): shown as one plain space.
final _spaces = RegExp(r'[\t\p{Zs}]', unicode: true);

/// Replaces every lone (unpaired) UTF-16 surrogate of [s] with U+FFFD, so
/// the text is well-formed and can be drawn (Flutter throws otherwise).
String _fixSurrogates(String s) {
  var ok = true;
  for (final r in s.runes) {
    if (r >= 0xD800 && r <= 0xDFFF) {
      ok = false;
      break;
    }
  }
  if (ok) return s;
  return String.fromCharCodes(
    s.runes.map((r) => r >= 0xD800 && r <= 0xDFFF ? 0xFFFD : r),
  );
}

/// Cleans [s]: removes invisible and control characters, turns U+2028 and
/// U+2029 into line breaks ([multiline]) or spaces, normalises line endings
/// and collapses runs of spaces (any Unicode space separator counts). Lone
/// surrogates become U+FFFD. Lines are trimmed; on a single line every
/// break becomes a space.
String cleanUserText(String s, {bool multiline = false}) {
  var t = _fixSurrogates(s)
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(RegExp(r'[\u2028\u2029]'), '\n')
      .replaceAll(_invisible, '')
      .replaceAll(_spaces, ' ');
  if (!multiline) t = t.replaceAll('\n', ' ');
  final lines = t
      .split('\n')
      .map((l) => l.replaceAll(RegExp(' {2,}'), ' ').trim())
      .toList();
  return lines.join('\n').replaceAll(RegExp('\n{3,}'), '\n\n').trim();
}

/// Number of Unicode code points in [s] (an emoji counts once).
int runeLength(String s) => s.runes.length;

/// The first [n] code points of [s]; never splits a surrogate pair, and
/// lone surrogates already in [s] become U+FFFD.
String truncateRunes(String s, int n) {
  if (n <= 0) return '';
  final t = _fixSurrogates(s);
  final runes = t.runes;
  if (runes.length <= n) return t;
  return String.fromCharCodes(runes.take(n));
}

/// Banners come from untrusted devices: keep short printable text only
/// (ASCII and Latin letters), at most 80 characters.
String cleanBanner(String s) {
  final t = s.replaceAll(RegExp(r'[^\x20-\x7E\u00A0-\u024F]'), ' ').trim();
  return t.length > 80 ? '${t.substring(0, 80)}…' : t;
}
