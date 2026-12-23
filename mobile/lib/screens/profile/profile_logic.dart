import 'package:flutter/material.dart';

String initialsOf(String first, String last) {
  final f = first.trim(), l = last.trim();
  final s = '${f.isEmpty ? '' : f[0]}${l.isEmpty ? '' : l[0]}'.toUpperCase();
  return s.isEmpty ? '?' : s;
}

const _avatarColors = [
  Color(0xFF4F4FD8), Color(0xFF0E9F6E), Color(0xFFD9480F), Color(0xFFC2255C),
  Color(0xFF1C7ED6), Color(0xFF7048E8), Color(0xFF0C8599), Color(0xFFB7791F),
];

/// Same name always gives the same colour (all palette colours are dark enough for white text).
Color avatarColor(String name) =>
    _avatarColors[name.trim().toLowerCase().codeUnits.fold<int>(0, (h, c) => (h * 31 + c) & 0x7fffffff) % _avatarColors.length];

String? validateName(String? v, String what) {
  final t = (v ?? '').trim();
  if (t.isEmpty) return 'Enter your $what';
  if (t.length > 100) return 'Use 100 characters or fewer';
  return null;
}

/// Optional. Digits with an optional leading +, spaces, dashes and brackets; 7-15 digits.
String? validatePhone(String? v) {
  final t = (v ?? '').trim();
  if (t.isEmpty) return null;
  if (!RegExp(r'^\+?[\d\s\-()]+$').hasMatch(t)) return 'Use digits only, with an optional + at the start';
  final n = t.replaceAll(RegExp(r'\D'), '').length;
  return n < 7 || n > 15 ? 'Enter a phone number with 7 to 15 digits' : null;
}

/// 0 = too short, 1 = weak, 2 = okay, 3 = strong.
int passwordStrength(String p) {
  if (p.length < 8) return 0;
  var s = 0;
  if (p.length >= 12) s++;
  if (RegExp(r'[a-z]').hasMatch(p) && RegExp(r'[A-Z]').hasMatch(p)) s++;
  if (RegExp(r'\d').hasMatch(p)) s++;
  if (RegExp(r'[^A-Za-z0-9]').hasMatch(p)) s++;
  return s >= 3 ? 3 : s == 2 ? 2 : 1;
}

const strengthLabels = ['Use at least 8 characters', 'Weak: add numbers, capitals or symbols', 'Okay: a longer password is safer', 'Strong'];
