import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/constants/app_theme.dart';
import '../../models/user_model.dart';
import '../../widgets/sync_chip.dart';
import '../../widgets/ui.dart';
import 'profile_logic.dart';
import 'profile_stats.dart';

const kMint = Color(0xFF7CF2C0);

/// How far the stat tiles reach up into the hero.
// The tiles used to overlap the hero, but a Transform inside a sliver paints under the pinned bar and clipped them. 0 = they sit just below it.
const kStatsOverlap = 0.0;
const _ringSize = 96.0;

/// Seven arcs, oldest first, today last (marked with a dot). [progress] 0..1 draws the filled arcs in once.
class WeekRingPainter extends CustomPainter {
  final List<bool> days;
  final double progress;
  final Color fill, empty, mark;
  const WeekRingPainter({required this.days, this.progress = 1, this.fill = kMint, this.empty = const Color(0x40FFFFFF), this.mark = Colors.white});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 9;
    final n = days.length;
    if (n == 0) return;
    final seg = 2 * math.pi / n, gap = 0.3, sweep = seg - gap;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 5;
    for (var i = 0; i < n; i++) {
      final start = -math.pi / 2 + i * seg + gap / 2;
      final rect = Rect.fromCircle(center: c, radius: r);
      canvas.drawArc(rect, start, sweep, false, p..color = empty);
      final k = days[i] ? (progress * n - i).clamp(0.0, 1.0) : 0.0;
      if (k > 0) canvas.drawArc(rect, start, sweep * k, false, p..color = fill);
    }
    final a = -math.pi / 2 + (n - 1) * seg + seg / 2;
    canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * (r + 8), 2.2, Paint()..color = mark);
  }

  @override
  bool shouldRepaint(WeekRingPainter oldDelegate) => oldDelegate.progress != progress || oldDelegate.days != days || oldDelegate.fill != fill || oldDelegate.empty != empty;
}

/// Avatar inside the 7-day ring. The ring draws in once on first open, unless animations are off.
class WeekRing extends StatefulWidget {
  final List<bool>? week;
  final Widget child;
  const WeekRing({super.key, required this.week, required this.child});
  @override
  State<WeekRing> createState() => _WeekRingState();
}

class _WeekRingState extends State<WeekRing> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.of(context).disableAnimations) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.week;
    final n = w?.where((x) => x).length;
    return Semantics(
      container: true,
      label: n == null ? null : 'Logged on $n of the last 7 days',
      child: SizedBox(
        width: _ringSize,
        height: _ringSize,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, child) => CustomPaint(painter: WeekRingPainter(days: w ?? List.filled(7, false), progress: Curves.easeOut.transform(_c.value)), child: child),
          child: Center(child: widget.child),
        ),
      ),
    );
  }
}

String weekLabel(List<bool>? week) => week == null ? '' : '${week.where((x) => x).length} of ${week.length} days logged this week';

Widget _chip(Widget child) => DecoratedBox(
      decoration: BoxDecoration(color: Colors.black.withOpacity(0.22), borderRadius: BorderRadius.circular(14)),
      child: child,
    );

/// Pinned, collapsing header: ring + name + chips at rest, small avatar + name when scrolled.
class ProfileHero extends StatelessWidget {
  final User user;
  final ProfileStats? stats;
  final VoidCallback onEdit;
  const ProfileHero({super.key, required this.user, required this.stats, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final top = mq.padding.top;
    final expanded = math.max(mq.size.height * 0.22, 250.0);
    final name = user.fullName.trim();
    final initials = initialsOf(user.firstName, user.lastName);
    const white = TextStyle(color: Colors.white);
    final label = weekLabel(stats?.week);
    return SliverAppBar(
      pinned: true,
      automaticallyImplyLeading: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: AppTheme.indigo,
      foregroundColor: Colors.white,
      toolbarHeight: 56,
      expandedHeight: expanded,
      leading: IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).maybePop()),
      actions: [
        IconButton(
          tooltip: 'Edit profile',
          style: IconButton.styleFrom(backgroundColor: Colors.white.withOpacity(0.18), foregroundColor: Colors.white, minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.edit_outlined, size: 20),
          onPressed: onEdit,
        ),
        const SizedBox(width: 8),
      ],
      flexibleSpace: LayoutBuilder(builder: (context, c) {
        final t = ((c.maxHeight - top - 56) / (expanded - 56)).clamp(0.0, 1.0);
        final collapsedOpacity = ((0.45 - t) / 0.45).clamp(0.0, 1.0);
        return DecoratedBox(
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppTheme.indigo, Color(0xFF6264EE)])),
          child: Stack(clipBehavior: Clip.hardEdge, children: [
            Positioned(
              right: -28,
              bottom: -36,
              child: ExcludeSemantics(
                child: Opacity(
                  opacity: 0.06,
                  child: Image.asset('assets/images/logo_mark.png', width: 220, height: 220, color: Colors.white, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                ),
              ),
            ),
            Positioned(
              left: 56,
              right: 64,
              top: top,
              height: 56,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  excluding: collapsedOpacity < 0.5,
                  child: Opacity(
                    opacity: collapsedOpacity,
                    child: Row(children: [
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: avatarColor(name), shape: BoxShape.circle, border: Border.all(color: Colors.white70, width: 1.5)),
                        child: Text(initials, style: white.copyWith(fontSize: 11, fontWeight: FontWeight.w800)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: white.copyWith(fontSize: 17, fontWeight: FontWeight.w800))),
                    ]),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: kStatsOverlap + 10,
              height: expanded - 56 - kStatsOverlap - 10,
              child: Opacity(
                opacity: (t * 1.6 - 0.3).clamp(0.0, 1.0),
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.2,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomLeft,
                    child: SizedBox(
                      width: c.maxWidth - 40,
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          WeekRing(
                            week: stats?.week,
                            child: Semantics(
                              label: 'Avatar for $name',
                              excludeSemantics: true,
                              child: Container(
                                width: 70,
                                height: 70,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(color: avatarColor(name), shape: BoxShape.circle),
                                child: Text(initials, style: white.copyWith(fontSize: 26, fontWeight: FontWeight.w800)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                              Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: white.copyWith(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.5, height: 1.1)),
                              const SizedBox(height: 3),
                              Text(user.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: white.copyWith(color: Colors.white.withOpacity(0.9), fontSize: 13.5)),
                              if (label.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: white.copyWith(color: kMint, fontSize: 13, fontWeight: FontWeight.w700)),
                              ],
                            ]),
                          ),
                        ]),
                        const SizedBox(height: 10),
                        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                          if (user.createdAt != null)
                            _chip(Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              child: Text('Member since ${DateFormat('MMM yyyy').format(user.createdAt!.toLocal())}', style: white.copyWith(fontSize: 11.5, fontWeight: FontWeight.w600)),
                            )),
                          _chip(const SyncChip(onDark: true)),
                        ]),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ]),
        );
      }),
    );
  }
}

/// Four stat tiles overlapping the hero's bottom edge; a 2x2 grid when the row would be cramped.
class ProfileStatsTiles extends StatelessWidget {
  final ProfileStats? stats;
  const ProfileStatsTiles({super.key, required this.stats});

  /// Height of the tiles block, so the overlap can be done without measuring.
  static double heightFor(BuildContext context) => _grid(context) ? 2 * _gridTile + 8 : _rowTile;
  static const _rowTile = 100.0, _gridTile = 80.0;
  static bool _grid(BuildContext context) {
    final mq = MediaQuery.of(context);
    return (mq.size.width - 32 - 24) / 4 < 70 || mq.textScaler.scale(1) > 1.3;
  }

  @override
  Widget build(BuildContext context) {
    final s = stats;
    String v(int? n) => s == null ? '…' : (n == null ? '—' : NumberFormat.decimalPattern().format(n));
    final grid = _grid(context);
    final sub = AppTheme.sub(context);
    final green = AppTheme.isDark(context) ? AppTheme.secondaryLightColor : AppTheme.secondaryColor;
    Widget tile(String key, IconData icon, Color color, int? n, String label) {
      final value = v(n);
      final number = FittedBox(fit: BoxFit.scaleDown, alignment: grid ? Alignment.centerLeft : Alignment.center, child: Text(value, key: ValueKey(key), style: AppTheme.amount(context, size: 20)));
      final text = FittedBox(fit: BoxFit.scaleDown, alignment: grid ? Alignment.centerLeft : Alignment.center, child: Text(label, maxLines: 1, style: TextStyle(fontSize: 11.5, color: sub, fontWeight: FontWeight.w600)));
      return Semantics(
        container: true,
        label: '$label: $value',
        excludeSemantics: true,
        child: SizedBox(
          height: grid ? _gridTile : _rowTile,
          child: FlowCard(
            padding: const EdgeInsets.all(10),
            child: grid
                ? Row(children: [
                    IconTile(icon: icon, color: color, size: 32),
                    const SizedBox(width: 10),
                    Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [number, text])),
                  ])
                : Column(mainAxisAlignment: MainAxisAlignment.center, children: [IconTile(icon: icon, color: color, size: 28), const SizedBox(height: 6), number, text]),
          ),
        ),
      );
    }

    final tiles = [
      tile('stat_tx', Icons.receipt_long_outlined, AppTheme.indigo, s?.transactions, 'Transactions'),
      tile('stat_streak', Icons.local_fire_department_outlined, AppTheme.warningColor, s?.streak, 'Day streak'),
      tile('stat_acc', Icons.account_balance_wallet_outlined, green, s?.accounts, 'Accounts'),
      tile('stat_bills', Icons.attach_file, const Color(0xFF64708F), s?.bills, 'Bills'),
    ];
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: KeyedSubtree(
        key: const ValueKey('profile_stats'),
        child: grid
            ? Column(children: [
                Row(children: [Expanded(child: tiles[0]), const SizedBox(width: 8), Expanded(child: tiles[1])]),
                const SizedBox(height: 8),
                Row(children: [Expanded(child: tiles[2]), const SizedBox(width: 8), Expanded(child: tiles[3])]),
              ])
            : Row(children: [for (var i = 0; i < 4; i++) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: tiles[i])]]),
      ),
    );
  }
}
