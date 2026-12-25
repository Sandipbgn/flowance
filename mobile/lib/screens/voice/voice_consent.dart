import 'package:flutter/material.dart';
import '../../core/constants/app_theme.dart';

const kVoiceConsentText = "Voice notes are sent securely to our server and to Google's Gemini to turn your words into transactions. Recordings are not kept.";

/// First use (and when the Profile switch is turned back on). True = agreed. Dismissing counts as "Not now"; nothing is stored here.
Future<bool> showVoiceConsentSheet(BuildContext context) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (c) => SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + MediaQuery.of(c).padding.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: AppTheme.indigo.withOpacity(0.12), borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.mic_none_rounded, color: AppTheme.indigo),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text('Add transactions by voice', style: Theme.of(c).textTheme.titleLarge)),
        ]),
        const SizedBox(height: 14),
        Text(kVoiceConsentText, key: const ValueKey('consent_text'), style: Theme.of(c).textTheme.bodyLarge),
        const SizedBox(height: 8),
        Text('You always check and edit everything before it is saved. You can turn this off any time in Profile > App > Voice entry.', style: Theme.of(c).textTheme.bodySmall),
        const SizedBox(height: 18),
        SizedBox(width: double.infinity, child: ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('Agree and continue'))),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now'))),
      ]),
    ),
  );
  return r == true;
}
