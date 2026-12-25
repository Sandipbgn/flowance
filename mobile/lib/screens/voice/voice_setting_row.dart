import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/voice/voice_service.dart';
import '../../widgets/settings_widgets.dart';
import 'voice_consent.dart';

/// Profile > App > Voice entry: shows the consent given on first use and withdraws it. Hidden while the server says voice is off.
class VoiceSettingRow extends StatefulWidget {
  const VoiceSettingRow({super.key});

  @override
  State<VoiceSettingRow> createState() => _VoiceSettingRowState();
}

class _VoiceSettingRowState extends State<VoiceSettingRow> {
  bool _on = false;

  @override
  void initState() {
    super.initState();
    final v = context.read<VoiceService?>();
    v?.refresh();
    v?.loadConsent().then((c) {
      if (mounted) setState(() => _on = c);
    });
  }

  Future<void> _change(bool want) async {
    final v = context.read<VoiceService>();
    if (want && !await showVoiceConsentSheet(context)) return; // turning it on shows the same disclosure as the first use
    await v.setConsent(want);
    if (mounted) setState(() => _on = want);
  }

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceService?>();
    if (v == null || !v.available) return const SizedBox.shrink();
    return SettingsSwitch(
      icon: Icons.mic_none_rounded,
      title: 'Voice entry',
      subtitle: _on ? 'On. Voice notes go to our server and Google Gemini. Recordings are not kept.' : 'Off. Turn on to add transactions by speaking.',
      value: _on,
      onChanged: _change,
    );
  }
}
