import 'dart:collection';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/catalog_repository.dart';
import '../../core/services/preferences_service.dart';
import '../../core/voice/voice_context.dart';
import '../../core/voice/voice_models.dart';
import '../../core/voice/voice_service.dart';
import 'voice_capture.dart';

const kVoiceCoaching = 'Say the amount, what it was for, and the day. You can say several. Hindi, Nepali and English all work.';

/// The recorder as a modal bottom sheet. Returns the server's answer, or null (cancelled / failed / nothing heard).
/// It cannot be dismissed by a stray swipe or scrim tap: Cancel (or Back) is the way out, and it discards the recording.
Future<VoiceResult?> showVoiceRecorderSheet(BuildContext context) => showModalBottomSheet<VoiceResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => const VoiceRecorderSheet(),
    );

class VoiceRecorderSheet extends StatefulWidget {
  const VoiceRecorderSheet({super.key});

  @override
  State<VoiceRecorderSheet> createState() => _VoiceRecorderSheetState();
}

class _VoiceRecorderSheetState extends State<VoiceRecorderSheet> with WidgetsBindingObserver {
  late final VoiceCaptureController _c;
  final _levels = ListQueue<double>.from(List.filled(28, 0.0));
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final cats = context.read<CategoryRepository>();
    final accounts = context.read<AccountRepository>();
    final prefs = context.read<PreferencesService>();
    final lang = WidgetsBinding.instance.platformDispatcher.locale.languageCode; // the phone's language: a hint for the model, not a setting
    _c = VoiceCaptureController(
      service: context.read<VoiceService>(),
      loadContext: () async => buildVoiceContext(
        now: DateTime.now(),
        currency: prefs.currency,
        uiLanguage: lang,
        categories: await cats.getCategories(),
        accounts: await accounts.getAccounts(),
      ),
    )..addListener(_onChange);
    _c.level.addListener(() {
      if (!mounted) return;
      setState(() {
        _levels.removeFirst();
        _levels.add(_c.level.value);
      });
    });
    _c.begin();
  }

  void _onChange() {
    if (_c.stage == CaptureStage.done && !_closing) {
      _closing = true;
      Navigator.of(context).pop(_c.result);
      return;
    }
    if (_c.error?.kind == VoiceFailure.disabled && !_closing) return; // shown as a message; the mic disappears on its own
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _c.onBackgrounded();
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    await _c.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final dark = AppTheme.isDark(context);
    final c = _c;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Container(
        decoration: BoxDecoration(color: dark ? AppTheme.nightCard : Colors.white, borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 40, height: 5, decoration: BoxDecoration(color: AppTheme.rule(context), borderRadius: BorderRadius.circular(3))),
              const SizedBox(height: 16),
              ..._body(context, c, t),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, VoiceCaptureController c, TextTheme t) {
    Widget notice() => c.notice == null
        ? const SizedBox.shrink()
        : Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(c.notice!, key: const ValueKey('voice_notice'), textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: AppTheme.warningColor, fontWeight: FontWeight.w600)));
    final cancel = TextButton(key: const ValueKey('voice_cancel'), onPressed: _close, child: const Text('Cancel'));
    switch (c.stage) {
      case CaptureStage.ready:
      case CaptureStage.askingPermission:
        return [
          Text('Add by voice', style: t.titleLarge),
          const SizedBox(height: 8),
          Text(kVoiceCoaching, textAlign: TextAlign.center, style: t.bodyMedium),
          const SizedBox(height: 16),
          notice(),
          _MicButton(label: 'Start recording', icon: Icons.mic_rounded, busy: c.stage == CaptureStage.askingPermission, onTap: c.begin),
          const SizedBox(height: 8),
          Text('Tap to start', style: t.bodySmall),
          const SizedBox(height: 8),
          cancel,
        ];
      case CaptureStage.denied:
        return [
          const Icon(Icons.mic_off_rounded, size: 44, color: AppTheme.errorColor),
          const SizedBox(height: 12),
          Text('Microphone is off', style: t.titleLarge),
          const SizedBox(height: 8),
          Text(
            c.permanentlyDenied
                ? 'Flowance needs the microphone to hear your voice note. You can allow it in your phone settings: Apps > Flowance > Permissions > Microphone.'
                : 'Flowance needs the microphone to hear your voice note. Nothing is recorded until you tap the microphone.',
            textAlign: TextAlign.center,
            style: t.bodyMedium,
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              key: const ValueKey('voice_denied_action'),
              onPressed: c.permanentlyDenied ? () => c.service.permission.openSettings() : c.begin,
              child: Text(c.permanentlyDenied ? 'Open settings' : 'Allow microphone'),
            ),
          ),
          cancel,
        ];
      case CaptureStage.recording:
        final max = Duration(seconds: c.maxSeconds);
        return [
          Semantics(
            label: 'Recording, ${fmtDuration(c.elapsed)} of ${fmtDuration(max)}',
            child: Text('${fmtDuration(c.elapsed)} / ${fmtDuration(max)}', key: const ValueKey('voice_timer'), style: t.headlineMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()], fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 14),
          SizedBox(height: 56, child: _LevelBars(levels: _levels.toList())),
          const SizedBox(height: 14),
          Text(kVoiceCoaching, textAlign: TextAlign.center, style: t.bodySmall),
          const SizedBox(height: 16),
          _MicButton(label: 'Stop recording', icon: Icons.stop_rounded, color: AppTheme.errorColor, onTap: c.stop),
          const SizedBox(height: 8),
          Text('Tap to stop', style: t.bodySmall),
          const SizedBox(height: 8),
          cancel,
        ];
      case CaptureStage.recorded:
        return [
          Text('Recording ready', style: t.titleLarge),
          const SizedBox(height: 10),
          notice(),
          SizedBox(width: double.infinity, child: ElevatedButton(key: const ValueKey('voice_send'), onPressed: c.send, child: const Text('Send'))),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: OutlinedButton(key: const ValueKey('voice_again'), onPressed: () {
            c.reset();
            c.begin();
          }, child: const Text('Record again'))),
          cancel,
        ];
      case CaptureStage.uploading:
        return [
          const SizedBox(width: 44, height: 44, child: CircularProgressIndicator(strokeWidth: 3.5)),
          const SizedBox(height: 16),
          Text('Understanding your voice note...', key: const ValueKey('voice_understanding'), textAlign: TextAlign.center, style: t.titleMedium),
          const SizedBox(height: 6),
          Text('This can take up to a minute.', style: t.bodySmall),
          const SizedBox(height: 10),
          notice(),
          cancel,
        ];
      case CaptureStage.error:
        final e = c.error!;
        return [
          const Icon(Icons.error_outline_rounded, size: 44, color: AppTheme.errorColor),
          const SizedBox(height: 12),
          Text(e.message, key: const ValueKey('voice_error'), textAlign: TextAlign.center, style: t.titleMedium),
          if (e.kind == VoiceFailure.disabled) ...[
            const SizedBox(height: 4),
            Text('The microphone button is hidden until it is back.', style: t.bodySmall, textAlign: TextAlign.center),
          ],
          const SizedBox(height: 16),
          if (e.retryable)
            SizedBox(width: double.infinity, child: ElevatedButton(key: const ValueKey('voice_retry'), onPressed: c.send, child: const Text('Try again')))
          else if (e.kind != VoiceFailure.disabled)
            SizedBox(width: double.infinity, child: ElevatedButton(key: const ValueKey('voice_retry'), onPressed: () {
              c.reset();
              c.begin();
            }, child: const Text('Record again'))),
          TextButton(key: const ValueKey('voice_cancel'), onPressed: _close, child: const Text('Close')),
        ];
      case CaptureStage.queued:
        return [
          const Icon(Icons.cloud_upload_outlined, size: 44, color: AppTheme.indigo),
          const SizedBox(height: 12),
          Text('Saved. We will process it when you are back online', key: const ValueKey('voice_queued'), textAlign: TextAlign.center, style: t.titleMedium),
          const SizedBox(height: 6),
          Text('We will ask you to check it before anything is added.', textAlign: TextAlign.center, style: t.bodySmall),
          const SizedBox(height: 16),
          SizedBox(width: double.infinity, child: ElevatedButton(key: const ValueKey('voice_queued_ok'), onPressed: _close, child: const Text('Done'))),
        ];
      case CaptureStage.done:
        return const [SizedBox(height: 80)];
    }
  }
}

class _MicButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final Color color;
  final bool busy;
  const _MicButton({required this.label, required this.icon, required this.onTap, this.color = AppTheme.indigo, this.busy = false});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: GestureDetector(
          key: ValueKey('voice_btn_${icon == Icons.stop_rounded ? 'stop' : 'start'}'),
          onTap: busy ? null : onTap,
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle, boxShadow: [BoxShadow(color: color.withOpacity(0.35), blurRadius: 18, offset: const Offset(0, 6))]),
            child: busy ? const Padding(padding: EdgeInsets.all(28), child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white)) : Icon(icon, color: Colors.white, size: 42),
          ),
        ),
      );
}

class _LevelBars extends StatelessWidget {
  final List<double> levels;
  const _LevelBars({required this.levels});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.center, children: [
          for (final l in levels)
            Container(
              width: 5,
              height: 6 + 50 * l.clamp(0.0, 1.0),
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(color: AppTheme.indigoLight.withOpacity(0.35 + 0.65 * l.clamp(0.0, 1.0)), borderRadius: BorderRadius.circular(3)),
            ),
        ]),
      );
}
