import 'package:flutter/services.dart';

/// Capitalises the first letter of every word as the user types.
///
/// Only first letters are changed — the rest of each word is kept exactly as
/// typed — so acronyms and brand spellings survive ("UPI", "4K", "McDonald",
/// "iPhone" → "IPhone" is the only casualty of a leading lowercase).
/// Words that are links, emails or @handles are left untouched, so pasting
/// "maps.app.goo.gl/x" or "name@gmail.com" into a titled field is safe.
///
/// The text length never changes, so the cursor and selection stay put.
class TitleCaseTextFormatter extends TextInputFormatter {
  const TitleCaseTextFormatter();

  static final RegExp _domainLike = RegExp(r'^[\w-]+(\.[\w-]+)+(/|$)');

  /// Characters after which a letter starts a new word.
  static bool _isBoundary(String ch) =>
      ch.trim().isEmpty || ch == '(' || ch == '/' || ch == '-' || ch == '"' || ch == '&';

  static bool _isProtectedWord(String word) {
    final w = word.toLowerCase();
    return w.contains('@') ||
        w.contains('://') ||
        w.startsWith('www.') ||
        _domainLike.hasMatch(w);
  }

  /// Title-cases [text] (pure function; also used outside text fields).
  static String apply(String text) {
    if (text.isEmpty) return text;
    final out = StringBuffer();
    var i = 0;
    while (i < text.length) {
      // Copy whitespace through.
      if (text[i].trim().isEmpty) {
        out.write(text[i]);
        i++;
        continue;
      }
      // One whitespace-separated word.
      var j = i;
      while (j < text.length && text[j].trim().isNotEmpty) {
        j++;
      }
      final word = text.substring(i, j);
      if (_isProtectedWord(word)) {
        out.write(word);
      } else {
        for (var k = 0; k < word.length; k++) {
          final ch = word[k];
          final startsWord = k == 0 || _isBoundary(word[k - 1]);
          final upper = ch.toUpperCase();
          // Skip letters whose uppercase is longer (e.g. "ß" → "SS") so the
          // text length — and therefore the cursor position — never changes.
          out.write(startsWord && upper.length == 1 ? upper : ch);
        }
      }
      i = j;
    }
    return out.toString();
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final titled = apply(newValue.text);
    if (titled == newValue.text) return newValue;
    return newValue.copyWith(text: titled);
  }
}

/// Decides whether a field should title-case its input. Credentials,
/// identifiers and links must keep the exact casing the user typed.
class TitleCasePolicy {
  const TitleCasePolicy._();

  static const _rawKeyboards = {
    'TextInputType.emailAddress',
    'TextInputType.url',
    'TextInputType.phone',
    'TextInputType.visiblePassword',
    'TextInputType.datetime',
  };

  static const _rawAutofill = {
    AutofillHints.username,
    AutofillHints.newUsername,
    AutofillHints.email,
    AutofillHints.password,
    AutofillHints.newPassword,
    AutofillHints.telephoneNumber,
    AutofillHints.url,
    AutofillHints.oneTimeCode,
  };

  static final RegExp _rawLabel = RegExp(
    r'user\s*name|e-?mail|password|\botp\b|verification code|\bcode\b|\bupi\b|'
    r'instagram|youtube|website|\blink\b|\burl\b|handle|phone|mobile|'
    r'amount|number|identifier|\bpin\b|\(₹\)|reference|\btxn\b|transaction|\bid\b',
    caseSensitive: false,
  );

  static bool shouldTitleCase({
    String? label,
    TextInputType? keyboardType,
    bool obscureText = false,
    Iterable<String>? autofillHints,
  }) {
    if (obscureText) return false;
    final kb = keyboardType;
    if (kb != null) {
      final name = kb.toJson()['name'] as String?;
      if (name == 'TextInputType.number' || _rawKeyboards.contains(name)) {
        return false;
      }
    }
    if (autofillHints != null && autofillHints.any(_rawAutofill.contains)) {
      return false;
    }
    if (label != null && _rawLabel.hasMatch(label)) return false;
    return true;
  }
}
