/// [number] with at most [decimals] decimals and no zeros at the end: 1.5, 1.
String shortNumber(double number, {required int decimals}) =>
    number.toStringAsFixed(decimals).replaceFirst(RegExp(r'\.?0+$'), '');
