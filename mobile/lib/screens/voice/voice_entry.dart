import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/voice/voice_service.dart';
import 'voice_consent.dart';
import 'voice_recorder_sheet.dart';
import 'voice_review_screen.dart';

/// The whole voice flow from a button: consent (first time) -> record -> upload -> review -> save.
/// Returns how many transactions were saved (0 when the user backed out at any step).
Future<int> startVoiceEntry(BuildContext context) async {
  final voice = context.read<VoiceService?>();
  if (voice == null) return 0;
  await voice.refresh();
  if (!context.mounted || !voice.available) return 0;
  if (!await voice.loadConsent()) {
    if (!context.mounted || !await showVoiceConsentSheet(context)) return 0;
    await voice.setConsent(true);
  }
  if (!context.mounted) return 0;
  final heard = await showVoiceRecorderSheet(context);
  if (heard == null || !context.mounted) return 0;
  final saved = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => VoiceReviewScreen(result: heard)));
  return saved ?? 0;
}
