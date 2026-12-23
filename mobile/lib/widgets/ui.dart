import 'package:flutter/material.dart';
import '../core/constants/app_theme.dart';

/// Icon + colour for a category name (default or custom).
class CatVisual {
  final IconData icon;
  final Color color;
  const CatVisual(this.icon, this.color);
}

CatVisual catVisual(String? raw) {
  final n = (raw ?? '').toLowerCase();
  bool has(List<String> k) => k.any(n.contains);
  if (has(['food', 'dining', 'grocer', 'restaurant'])) return const CatVisual(Icons.restaurant, AppTheme.foodColor);
  if (has(['transport', 'travel', 'fuel', 'taxi'])) return const CatVisual(Icons.directions_bus_filled_outlined, AppTheme.transportColor);
  if (has(['shop', 'personal', 'cloth'])) return const CatVisual(Icons.shopping_bag_outlined, AppTheme.shoppingColor);
  if (has(['entertain', 'fun', 'movie'])) return const CatVisual(Icons.movie_outlined, AppTheme.entertainmentColor);
  if (has(['health', 'medic', 'pharm'])) return const CatVisual(Icons.favorite_border, AppTheme.healthcareColor);
  if (has(['util', 'bill', 'housing', 'rent'])) return const CatVisual(Icons.receipt_long_outlined, AppTheme.housingColor);
  if (has(['educat', 'school'])) return const CatVisual(Icons.school_outlined, AppTheme.transportColor);
  if (has(['insur'])) return const CatVisual(Icons.shield_outlined, AppTheme.healthcareColor);
  if (has(['saving'])) return const CatVisual(Icons.savings_outlined, AppTheme.secondaryColor);
  if (has(['debt', 'loan'])) return const CatVisual(Icons.account_balance_outlined, AppTheme.errorColor);
  if (has(['salary', 'wage'])) return const CatVisual(Icons.trending_up, AppTheme.secondaryColor);
  if (has(['freelance', 'work'])) return const CatVisual(Icons.work_outline, AppTheme.transportColor);
  if (has(['business'])) return const CatVisual(Icons.storefront_outlined, AppTheme.foodColor);
  if (has(['gift'])) return const CatVisual(Icons.card_giftcard, AppTheme.entertainmentColor);
  if (has(['interest', 'invest', 'dividend'])) return const CatVisual(Icons.percent, AppTheme.healthcareColor);
  return const CatVisual(Icons.more_horiz, AppTheme.otherColor);
}

String capitalize(String s) {
  final t = s.trim();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

/// White rounded card (flat in dark mode).
class FlowCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  const FlowCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap});

  @override
  Widget build(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final radius = BorderRadius.circular(20);
    // The fill lives in the same decoration as the shadow: a shadow painted over a separate fill
    // would darken the inside of the card.
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.card(context),
        borderRadius: radius,
        boxShadow: dark ? null : const [BoxShadow(color: Color(0x0F14162B), blurRadius: 6, offset: Offset(0, 1))],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Rounded square with an icon on a tint of [color].
class IconTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  const IconTile({super.key, required this.icon, required this.color, this.size = 42});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(size * 0.3)),
        child: Icon(icon, color: color, size: size * 0.52),
      );
}

/// Progress bar; [pace] (0..1) draws a tick for "where today is in the month".
class FlowBar extends StatelessWidget {
  final double value;
  final Color color;
  final double height;
  final double? pace;
  const FlowBar({super.key, required this.value, required this.color, this.height = 7, this.pace});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return SizedBox(
        height: height + (pace != null ? 6 : 0),
        child: Stack(alignment: Alignment.centerLeft, children: [
          Container(height: height, decoration: BoxDecoration(color: AppTheme.track(context), borderRadius: BorderRadius.circular(height))),
          Container(height: height, width: w * value.clamp(0.0, 1.0), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(height))),
          if (pace != null)
            Positioned(
              left: (w * pace!.clamp(0.0, 1.0)) - 1,
              child: Container(width: 2, height: height + 6, color: Theme.of(context).colorScheme.onSurface),
            ),
        ]),
      );
    });
  }
}

/// Indigo header band used by Home and Add.
class GradientHeader extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const GradientHeader({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(20, 12, 20, 24)});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: const BoxDecoration(gradient: AppTheme.headerGradient),
        child: child,
      );
}

/// Smooth area chart for a list of values (e.g. spending per day).
class TrendChart extends StatelessWidget {
  final List<double> values;
  final double height;
  const TrendChart({super.key, required this.values, this.height = 96});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _TrendPainter(values, AppTheme.indigo)),
      );
}

class _TrendPainter extends CustomPainter {
  final List<double> v;
  final Color color;
  _TrendPainter(this.v, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (v.length < 2) return;
    final maxV = v.reduce((a, b) => a > b ? a : b);
    final top = maxV <= 0 ? 1.0 : maxV;
    const pad = 8.0;
    final pts = <Offset>[
      for (var i = 0; i < v.length; i++)
        Offset(i * size.width / (v.length - 1), size.height - pad - (v[i] / top) * (size.height - 2 * pad)),
    ];
    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = i > 0 ? pts[i - 1] : pts[i];
      final p1 = pts[i], p2 = pts[i + 1];
      final p3 = i + 2 < pts.length ? pts[i + 2] : p2;
      double clampY(double y) => y.clamp(0.0, size.height);
      line.cubicTo(
        p1.dx + (p2.dx - p0.dx) / 6, clampY(p1.dy + (p2.dy - p0.dy) / 6),
        p2.dx - (p3.dx - p1.dx) / 6, clampY(p2.dy - (p3.dy - p1.dy) / 6),
        p2.dx, p2.dy,
      );
    }
    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withOpacity(0.28), color.withOpacity(0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) => old.v != v || old.color != color;
}
