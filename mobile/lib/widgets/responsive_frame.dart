import 'package:flutter/material.dart';

/// App-wide frame so every screen behaves on notches, Dynamic Island, landscape, foldables and tablets:
/// 1. a hinge/fold (Surface Duo, Galaxy Fold) pushes the app onto one screen instead of drawing under the hinge,
/// 2. left/right safe insets (landscape notch / Dynamic Island) become padding, so screens that only handle the
///    top and bottom inset still avoid them,
/// 3. very wide windows (tablet, unfolded, iPad) keep a phone-width column centred.
/// Top and bottom insets are left alone: each screen already pads for the status bar / home indicator.
const kMaxContentWidth = 720.0;

class ResponsiveFrame extends StatelessWidget {
  final Widget child;
  const ResponsiveFrame({super.key, required this.child});

  @override
  Widget build(BuildContext context) => DisplayFeatureSubScreen(child: Builder(builder: (context) {
        final mq = MediaQuery.of(context);
        final bg = Theme.of(context).scaffoldBackgroundColor;
        return ColoredBox(
          color: bg,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
              child: Padding(
                padding: EdgeInsets.only(left: mq.padding.left, right: mq.padding.right),
                child: MediaQuery(data: mq.removePadding(removeLeft: true, removeRight: true), child: child),
              ),
            ),
          ),
        );
      }));
}
