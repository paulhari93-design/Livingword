/// Finding Tamil titles by typing in English letters: "yesu" finds இயேசு, "kiristhu" or
/// "kristu" finds கிறிஸ்து, "jebam" finds ஜெபம்.
///
/// Both sides become the same simple "sound key" (lower-case Latin letters):
///   Tamil   → each letter by its sound (ட and த → t, ழ ள ல → l, ற ர → r, ண ந ன → n …)
///   English → the usual spellings folded the same way (th → t, zh → l, b → p, j → s …)
/// and then one is looked for inside the other. When that finds nothing, the same is tried
/// with the vowels left out (people spell vowels in many ways), for 3 or more consonants.
library;

const _vowels = {
  'அ': 'a', 'ஆ': 'a', 'இ': 'i', 'ஈ': 'i', 'உ': 'u', 'ஊ': 'u', 'எ': 'e', 'ஏ': 'e',
  'ஐ': 'ai', 'ஒ': 'o', 'ஓ': 'o', 'ஔ': 'au',
};
const _signs = {
  'ா': 'a', 'ி': 'i', 'ீ': 'i', 'ு': 'u', 'ூ': 'u', 'ெ': 'e', 'ே': 'e', 'ை': 'ai',
  'ொ': 'o', 'ோ': 'o', 'ௌ': 'au', 'ௗ': 'u',
};
const _consonants = {
  'க': 'k', 'ங': 'n', 'ச': 's', 'ஞ': 'n', 'ட': 't', 'ண': 'n', 'த': 't', 'ந': 'n',
  'ப': 'p', 'ம': 'm', 'ய': 'y', 'ர': 'r', 'ல': 'l', 'வ': 'v', 'ழ': 'l', 'ள': 'l',
  'ற': 'r', 'ன': 'n', 'ஜ': 's', 'ஷ': 's', 'ஸ': 's', 'ஹ': 'h', 'ஶ': 's',
};
const _virama = '்';

String _collapse(String s) {
  // Doubled letters count once (க்க / "kk" → k; "aa" → a).
  final b = StringBuffer();
  String? last;
  for (final ch in s.split('')) {
    if (ch != last) b.write(ch);
    last = ch;
  }
  return b.toString();
}

/// The sound key of Tamil text (other letters are dropped).
String tamilKey(String text) {
  final b = StringBuffer();
  final chars = text.runes.map(String.fromCharCode).toList();
  for (var i = 0; i < chars.length; i++) {
    final c = chars[i];
    final v = _vowels[c];
    if (v != null) {
      b.write(v);
      continue;
    }
    final k = _consonants[c];
    if (k == null) continue; // (spaces, punctuation, English, ஃ …)
    b.write(k);
    final next = i + 1 < chars.length ? chars[i + 1] : '';
    if (next == _virama) {
      i++; // no vowel
    } else if (_signs.containsKey(next)) {
      b.write(_signs[next]);
      i++;
    } else {
      b.write('a'); // the vowel every consonant carries
    }
  }
  return _collapse(b.toString());
}

const _pairs = [
  ('zh', 'l'), ('sh', 's'), ('ch', 's'), ('th', 't'), ('dh', 't'), ('ng', 'n'), ('nj', 'n'),
  ('kh', 'k'), ('gh', 'k'), ('ph', 'p'), ('bh', 'p'), ('jh', 's'),
  ('ee', 'i'), ('ii', 'i'), ('oo', 'u'), ('uu', 'u'), ('aa', 'a'),
];
const _singles = {
  'b': 'p', 'g': 'k', 'd': 't', 'j': 's', 'c': 's', 'z': 'l', 'w': 'v', 'f': 'p', 'q': 'k',
  'x': 's',
};

/// The sound key of something typed in English letters.
String latinKey(String typed) {
  var s = typed.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
  for (final (from, to) in _pairs) {
    s = s.replaceAll(from, to);
  }
  s = s.split('').map((ch) => _singles[ch] ?? ch).join();
  return _collapse(s);
}

String _consonantsOnly(String key) => key.replaceAll(RegExp(r'[aeiou]'), '');

final _cache = <String, (String, String)>{};

/// True when [query] (typed in English letters) sounds like part of the Tamil [text].
bool romanMatch(String text, String query) {
  if (!RegExp(r'[a-zA-Z]').hasMatch(query) || RegExp(r'[஀-௿]').hasMatch(query)) return false;
  final q = latinKey(query);
  if (q.length < 2) return false;
  final keys = _cache.putIfAbsent(text, () {
    final k = tamilKey(text);
    return (k, _consonantsOnly(k));
  });
  if (keys.$1.isEmpty) return false;
  if (keys.$1.contains(q)) return true;
  final qc = _consonantsOnly(q);
  return qc.length >= 3 && keys.$2.contains(qc);
}
