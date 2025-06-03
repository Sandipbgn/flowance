import 'package:flutter/material.dart';
// import 'package:fl_chart/fl_chart.dart'; // Temporarily commented out

/// Utility class to fix fl_chart compatibility issues with newer Flutter versions
class ChartTextStyleHelper {
  /// A safer implementation of getThemeAwareTextStyle that avoids using
  /// MediaQuery.boldTextOverride which causes compilation errors
  static TextStyle getTextStyle(BuildContext context, TextStyle? textStyle) {
    final theme = Theme.of(context);
    TextStyle effectiveTextStyle = textStyle ?? const TextStyle();

    if (effectiveTextStyle.fontSize == null) {
      effectiveTextStyle = effectiveTextStyle.copyWith(
        fontSize: 12, // Default size if not specified
      );
    }

    // Apply theme defaults but don't use MediaQuery.boldTextOverride
    if (effectiveTextStyle.color == null) {
      effectiveTextStyle = effectiveTextStyle.copyWith(
        color: theme.colorScheme.onSurface,
      );
    }

    return effectiveTextStyle;
  }
}

/// Temporary placeholder for charts while fl_chart is disabled
class PlaceholderChart extends StatelessWidget {
  final String title;
  final double height;

  const PlaceholderChart({
    super.key,
    this.title = 'Chart',
    this.height = 200,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.grey.shade200,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.bar_chart, size: 48, color: Colors.grey.shade600),
          const SizedBox(height: 8),
          Text(
            title,
            style: TextStyle(color: Colors.grey.shade600),
          ),
          const Text(
            'Charts temporarily disabled',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }
}

/// A wrapper around LineChart that handles incompatibilities
class SafeLineChart extends StatelessWidget {
  final dynamic data;
  final String title;

  const SafeLineChart({super.key, required this.data, this.title = 'Line Chart'});

  @override
  Widget build(BuildContext context) {
    // Return placeholder while fl_chart is disabled
    return PlaceholderChart(title: title);
  }
}

/// A wrapper around BarChart that handles incompatibilities
class SafeBarChart extends StatelessWidget {
  final dynamic data;
  final String title;

  const SafeBarChart({super.key, required this.data, this.title = 'Bar Chart'});

  @override
  Widget build(BuildContext context) {
    // Return placeholder while fl_chart is disabled
    return PlaceholderChart(title: title);
  }
}

/// A wrapper around PieChart that handles incompatibilities
class SafePieChart extends StatelessWidget {
  final dynamic data;
  final String title;

  const SafePieChart({super.key, required this.data, this.title = 'Pie Chart'});

  @override
  Widget build(BuildContext context) {
    // Return placeholder while fl_chart is disabled
    return PlaceholderChart(title: title);
  }
}
