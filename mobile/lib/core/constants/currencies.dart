/// Built-in currency list; identical to the server's `GET /meta/currencies` (DECISIONS D2).
/// Choosing a currency only labels amounts; converting them is a separate, confirmed action (phase4-currency.md).
class Currency {
  final String code, symbol, name;
  final int decimals;
  const Currency(this.code, this.symbol, this.decimals, this.name);

  /// Lakh grouping (1,00,000) is used for these currencies.
  bool get lakh => const {'NPR', 'INR', 'BDT', 'PKR'}.contains(code);

  factory Currency.fromJson(Map<String, dynamic> j) =>
      Currency('${j['code']}', '${j['symbol']}', (j['decimals'] as num?)?.toInt() ?? 2, '${j['name']}');
}

const kCurrencies = [
  Currency('NPR', 'Rs', 2, 'Nepalese rupee'),
  Currency('INR', '₹', 2, 'Indian rupee'),
  Currency('USD', r'$', 2, 'US dollar'),
  Currency('EUR', '€', 2, 'Euro'),
  Currency('GBP', '£', 2, 'British pound'),
  Currency('AUD', r'A$', 2, 'Australian dollar'),
  Currency('CAD', r'C$', 2, 'Canadian dollar'),
  Currency('JPY', '¥', 0, 'Japanese yen'),
  Currency('CNY', 'CN¥', 2, 'Chinese yuan'),
  Currency('AED', 'AED', 2, 'UAE dirham'),
  Currency('SGD', r'S$', 2, 'Singapore dollar'),
  Currency('MYR', 'RM', 2, 'Malaysian ringgit'),
  Currency('BDT', '৳', 2, 'Bangladeshi taka'),
  Currency('PKR', 'Rs', 2, 'Pakistani rupee'),
  Currency('LKR', 'Rs', 2, 'Sri Lankan rupee'),
  Currency('THB', '฿', 2, 'Thai baht'),
  Currency('KRW', '₩', 0, 'South Korean won'),
  Currency('CHF', 'CHF', 2, 'Swiss franc'),
  Currency('SEK', 'kr', 2, 'Swedish krona'),
  Currency('NZD', r'NZ$', 2, 'New Zealand dollar'),
  Currency('ZAR', 'R', 2, 'South African rand'),
  Currency('BRL', r'R$', 2, 'Brazilian real'),
];

/// The currency for [code]; unknown codes get a 2-decimal currency labelled with the code.
Currency currencyFor(String code) =>
    kCurrencies.firstWhere((c) => c.code == code, orElse: () => Currency(code, code, 2, code));

String _group(String digits, bool lakh) {
  if (digits.length <= 3) return digits;
  final head = digits.substring(0, digits.length - 3), tail = digits.substring(digits.length - 3);
  final re = lakh ? RegExp(r'\B(?=(\d{2})+(?!\d))') : RegExp(r'\B(?=(\d{3})+(?!\d))');
  return '${head.replaceAllMapped(re, (_) => ',')},$tail';
}

/// "Rs 1,200", "$1,200.50", "-₹1,00,000", "¥1,200". Whole amounts carry no decimals;
/// symbols ending in a letter get a space. NaN/infinity show as zero.
String formatCurrency(num amount, Currency c) {
  final scale = [1.0, 10.0, 100.0, 1000.0][c.decimals.clamp(0, 3)];
  final v = amount.isFinite ? (amount * scale).roundToDouble() / scale : 0.0;
  final whole = c.decimals == 0 || v == v.roundToDouble();
  final fixed = v.abs().toStringAsFixed(whole ? 0 : c.decimals);
  final parts = fixed.split('.');
  final body = _group(parts[0], c.lakh) + (parts.length > 1 ? '.${parts[1]}' : '');
  final neg = v < 0 && fixed.contains(RegExp(r'[1-9]'));
  final space = RegExp(r'[A-Za-z]$').hasMatch(c.symbol) ? ' ' : '';
  return '${neg ? '-' : ''}${c.symbol}$space$body';
}
