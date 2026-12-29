/// The colour [rgb], 0xRRGGBB, as `#RRGGBB`.
String colourCode(int rgb) => '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// The colour that [code] is, as #RRGGBB or #RGB, with or without the #. Null when it is none.
int? parseColourCode(String code) {
  final digits = RegExp(r'^#?([0-9a-f]{3}|[0-9a-f]{6})$', caseSensitive: false).firstMatch(code)?[1];
  if (digits == null) return null;
  return int.parse(digits.length == 6 ? digits : [for (final digit in digits.split('')) digit * 2].join(), radix: 16);
}
