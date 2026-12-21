import 'package:flutter_test/flutter_test.dart';
import 'package:netconfig/core/text.dart';

bool _hasLoneSurrogate(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c >= 0xD800 && c <= 0xDBFF) {
      if (i + 1 >= s.length) return true;
      final n = s.codeUnitAt(i + 1);
      if (n < 0xDC00 || n > 0xDFFF) return true;
      i++;
    } else if (c >= 0xDC00 && c <= 0xDFFF) {
      return true;
    }
  }
  return false;
}

void main() {
  group('cleanUserText removes', () {
    for (final MapEntry(key: name, value: ch) in {
      'NUL (C0)': '\u0000',
      'unit separator (C0)': '\u001F',
      'DEL': '\u007F',
      'next line (C1)': '\u0085',
      'C1 range end': '\u009F',
      'soft hyphen': '\u00AD',
      'Arabic letter mark': '\u061C',
      'zero-width space': '\u200B',
      'zero-width non-joiner': '\u200C',
      'left-to-right mark': '\u200E',
      'right-to-left override': '\u202E',
      'left-to-right embedding': '\u202A',
      'left-to-right isolate': '\u2066',
      'pop directional isolate': '\u2069',
      'word joiner': '\u2060',
      'byte order mark': '\uFEFF',
      'bell': '\u0007',
      'escape': '\u001B',
      'combining grapheme joiner': '\u034F',
      'Hangul choseong filler': '\u115F',
      'Hangul jungseong filler': '\u1160',
      'Hangul filler': '\u3164',
      'halfwidth Hangul filler': '\uFFA0',
      'Mongolian vowel separator': '\u180E',
      'interlinear annotation anchor': '\uFFF9',
      'interlinear annotation terminator': '\uFFFB',
      'tag character A': '\u{E0041}',
      'tag range start': '\u{E0000}',
      'cancel tag': '\u{E007F}',
    }.entries) {
      test(name, () {
        expect(cleanUserText('ab${ch}cd'), 'abcd');
        expect(cleanUserText('ab${ch}cd', multiline: true), 'abcd');
      });
    }
  });

  test('lone surrogates become U+FFFD', () {
    for (final bad in ['\uD800', '\uDC00', '\uDBFF', '\uDFFF']) {
      final t = cleanUserText('a${bad}b');
      expect(t, 'a\uFFFDb', reason: bad.codeUnitAt(0).toRadixString(16));
      expect(_hasLoneSurrogate(t), isFalse);
      expect(cleanUserText('a${bad}b', multiline: true), 'a\uFFFDb');
    }
    // A high surrogate at the very end, and a reversed pair.
    expect(cleanUserText('ab\uD83D'), 'ab\uFFFD');
    expect(cleanUserText('\uDE00\uD83D'), '\uFFFD\uFFFD');
    // Valid pairs are untouched.
    expect(cleanUserText('a😀b'), 'a😀b');
  });

  test('truncateRunes repairs lone surrogates', () {
    expect(truncateRunes('a\uD800b', 10), 'a\uFFFDb');
    expect(truncateRunes('a\uDC00bcd', 2), 'a\uFFFD');
    expect(_hasLoneSurrogate(truncateRunes('\uD800\uD800\uD800', 2)), isFalse);
  });

  test('Unicode spaces become plain spaces and collapse', () {
    for (final sp in [
      '\u00A0',
      '\u2000',
      '\u2007',
      '\u200A',
      '\u202F',
      '\u205F',
      '\u3000',
      '\u1680',
    ]) {
      final r = sp.codeUnitAt(0).toRadixString(16);
      expect(cleanUserText('a$sp$sp${sp}b'), 'a b', reason: r);
      expect(cleanUserText('${sp}a$sp'), 'a', reason: r);
      expect(cleanUserText('a $sp b', multiline: true), 'a b', reason: r);
    }
  });

  test('line and paragraph separators', () {
    expect(cleanUserText('a\u2028b', multiline: true), 'a\nb');
    expect(cleanUserText('a\u2029b', multiline: true), 'a\nb');
    expect(cleanUserText('a\u2028b'), 'a b');
    expect(cleanUserText('a\u2029b'), 'a b');
  });

  test('line endings are normalised', () {
    expect(cleanUserText('a\r\nb\rc', multiline: true), 'a\nb\nc');
    expect(cleanUserText('a\r\nb\nc'), 'a b c');
  });

  test('spaces and tabs collapse, lines are trimmed', () {
    expect(cleanUserText('  a \t  b  '), 'a b');
    expect(cleanUserText(' a  \n  b ', multiline: true), 'a\nb');
    expect(cleanUserText('a\n\n\n\nb', multiline: true), 'a\n\nb');
  });

  test('accents, Malagasy and emoji are kept', () {
    const s = 'Ça marche, Miora ! Manao ahoana ianao ? 👍🏽 ñ ô';
    expect(cleanUserText(s), s);
    expect(cleanUserText('👨‍👩‍👧'), '👨‍👩‍👧');
  });

  test('runeLength counts code points', () {
    expect(runeLength('abc'), 3);
    expect(runeLength('😀😀'), 2);
    expect('😀😀'.length, 4);
  });

  test('truncateRunes never cuts a surrogate pair', () {
    const s = '😀😁😂🤣😃';
    for (var n = 0; n <= 6; n++) {
      final t = truncateRunes(s, n);
      expect(_hasLoneSurrogate(t), isFalse, reason: 'n=$n');
      expect(runeLength(t), n.clamp(0, 5));
    }
    expect(truncateRunes('abc', 10), 'abc');
    expect(truncateRunes('abc', -1), '');
  });

  test('cleanBanner keeps short Latin text only', () {
    expect(cleanBanner('  SSH-2.0-OpenSSH_9.6  '), 'SSH-2.0-OpenSSH_9.6');
    expect(cleanBanner('Routeur\u0007 Ébène'), 'Routeur  Ébène');
    expect(cleanBanner('a\u202Eb'), 'a b');
    final long = cleanBanner('x' * 200);
    expect(long, '${'x' * 80}…');
  });
}
