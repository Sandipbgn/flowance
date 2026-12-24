import 'package:flutter_test/flutter_test.dart';
import 'package:flowance/screens/add/add_form_logic.dart';

String type(String keys, [String start = '0']) => keys.split('').fold(start, applyKey);

void main() {
  test('sanitizeAmount: typing and pasting obey the keypad rules', () {
    expect(sanitizeAmount(''), '');
    expect(sanitizeAmount('abc'), '');
    expect(sanitizeAmount('12.345'), '12.34');
    expect(sanitizeAmount('12,5'), '12.5'); // comma keyboards
    expect(sanitizeAmount('1.2.3'), '1.23');
    expect(sanitizeAmount('.5'), '0.5');
    expect(sanitizeAmount('000'), '0');
    expect(sanitizeAmount('1234567890'), '123456789');
    expect(sanitizeAmount('-5'), '5'); // no negatives
    expect(sanitizeAmount('1 234'), '1234');
    expect(amountState(''), '0');
  });
  test('digits replace the lone zero and then append', () {
    expect(type('450'), '450');
    expect(type('007'), '7');
  });
  test('decimal point works once and keeps two decimals', () {
    expect(type('12.5'), '12.5');
    expect(type('12.5.5'), '12.55');
    expect(type('12.345'), '12.34');
    expect(type('.5'), '0.5');
  });
  test('backspace deletes and never leaves an empty amount', () {
    expect(applyKey('450', 'b'), '45');
    expect(applyKey('4', 'b'), '0');
    expect(applyKey('0', 'b'), '0');
  });
  test('amount is capped at nine integer digits, decimals still allowed', () {
    expect(type('1234567890'), '123456789');
    expect(type('1234567890.55'), '123456789.55');
  });
  test('leading zeros collapse and a leading dot becomes 0.', () {
    expect(type('0000'), '0');
    expect(type('.'), '0.');
    expect(type('.05'), '0.05');
  });
}
