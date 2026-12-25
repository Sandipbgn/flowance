import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/voice/voice_note.dart';
import '../../core/voice/voice_queue.dart';
import 'voice_review_screen.dart' show VoiceReviewScreen, fmtVoiceMoment;

/// "tomorrow at 6:36 pm", "today at ...", "on 27 Dec at ..."; "soon" when the time has already come.
String whenSaved(DateTime at, DateTime now) {
  if (!at.isAfter(now)) return 'soon';
  final t = fmtVoiceMoment(at).split(', ').last;
  final days = DateTime(at.year, at.month, at.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  if (days == 0) return 'today at $t';
  if (days == 1) return 'tomorrow at $t';
  return 'on ${fmtVoiceMoment(at).replaceAll(', ', ' at ')}';
}

String _time(DateTime t, DateTime now) {
  final m = fmtVoiceMoment(t);
  final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
  return sameDay ? m.split(', ').last : m;
}

String bannerText(VoiceNote n, DateTime now) {
  final c = n.result?.drafts.length ?? 0;
  return 'Voice note from ${_time(n.recordedAt, now)} is ready to review ($c ${c == 1 ? 'entry' : 'entries'}). '
      'It will be saved automatically ${whenSaved(n.expiresAt ?? now, now)}.';
}

/// Opens the review for one ready note. Saving (all ticked cards) closes the note; leaving keeps it in the inbox.
Future<void> openVoiceNote(BuildContext context, VoiceNote n) async {
  final q = context.read<VoiceQueue>();
  final r = n.result;
  if (r == null) return;
  final saved = await Navigator.of(context).push<int>(MaterialPageRoute(
    builder: (_) => VoiceReviewScreen(result: r, recordedAt: n.recordedAt, onPartialSave: (refs) => q.removeDrafts(n.id, refs)),
  ));
  if ((saved ?? 0) > 0) await q.markSaved(n.id);
}

/// Home: a calm line when a voice note is ready (or still waiting to be sent). Hidden when there is nothing.
class VoiceInboxBanner extends StatelessWidget {
  const VoiceInboxBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final q = context.watch<VoiceQueue?>();
    if (q == null) return const SizedBox.shrink();
    final ready = q.ready.toList(), waiting = q.waiting.toList();
    if (ready.isEmpty && waiting.isEmpty) return const SizedBox.shrink();
    final now = DateTime.now();
    final failed = waiting.where((n) => n.status == VoiceNoteStatus.failed).length;
    final String text;
    VoidCallback onTap = () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VoiceInboxScreen()));
    if (ready.length == 1) {
      text = bannerText(ready.first, now);
      onTap = () => openVoiceNote(context, ready.first);
    } else if (ready.isNotEmpty) {
      text = '${ready.length} voice notes are ready to review. Each is saved automatically 24 hours after it was processed.';
    } else if (failed > 0) {
      text = failed == 1 ? 'A voice note could not be sent. Tap to try again.' : '$failed voice notes could not be sent. Tap to try again.';
    } else {
      text = waiting.length == 1 ? 'A voice note is waiting to be sent. We will do it when you are back online.' : '${waiting.length} voice notes are waiting to be sent. We will do it when you are back online.';
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Semantics(
        button: true,
        child: InkWell(
          key: const ValueKey('voice_banner'),
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: AppTheme.indigo.withOpacity(0.10), borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.indigo.withOpacity(0.35))),
            child: Row(children: [
              const Icon(Icons.mic_rounded, color: AppTheme.indigo),
              const SizedBox(width: 12),
              Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
              const Icon(Icons.chevron_right),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Every voice note that is ready, waiting or could not be sent.
class VoiceInboxScreen extends StatelessWidget {
  const VoiceInboxScreen({super.key});

  Future<void> _delete(BuildContext context, VoiceNote n) async {
    final q = context.read<VoiceQueue>();
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this voice note?'),
        content: const Text('Nothing from it will be saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes == true) await q.dismiss(n.id);
  }

  @override
  Widget build(BuildContext context) {
    final q = context.watch<VoiceQueue>();
    final now = DateTime.now();
    final items = [...q.ready, ...q.waiting];
    return Scaffold(
      appBar: AppBar(title: const Text('Voice notes')),
      body: items.isEmpty
          ? const Center(child: Text('No voice notes waiting.'))
          : ListView(padding: const EdgeInsets.all(16), children: [
              for (final n in items)
                Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Recorded ${fmtVoiceMoment(n.recordedAt)}', style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Text(
                        switch (n.status) {
                          VoiceNoteStatus.ready => bannerText(n, now).split('. ').skip(1).join('. '),
                          VoiceNoteStatus.failed => 'We could not send this one.',
                          VoiceNoteStatus.processing => 'Being processed now.',
                          _ => 'Waiting to be sent.',
                        },
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 8),
                      Row(children: [
                        if (n.status == VoiceNoteStatus.ready) FilledButton(key: ValueKey('review_${n.id}'), onPressed: () => openVoiceNote(context, n), child: const Text('Review')),
                        if (n.status == VoiceNoteStatus.failed && n.path != null) FilledButton(key: ValueKey('retry_${n.id}'), onPressed: () => q.retry(n.id), child: const Text('Retry')),
                        const SizedBox(width: 8),
                        TextButton(key: ValueKey('delete_${n.id}'), onPressed: () => _delete(context, n), child: const Text('Delete')),
                      ]),
                    ]),
                  ),
                ),
            ]),
    );
  }
}
