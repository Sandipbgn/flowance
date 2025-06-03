import 'package:flutter/material.dart';

/// Utils class used by the chart
class Utils {
  /// Calculates the position of a point on a circle given [center], [radius] and [angle]
  static Offset calculateRotationOffset(Size size, double degrees) {
    final double radians = degrees * (3.1415927 / 180.0);
    final double width = size.width;
    final double height = size.height;

    final double rotatedWidth =
        width * radians.cos().abs() + height * radians.sin().abs();
    final double rotatedHeight =
        height * radians.cos().abs() + width * radians.sin().abs();

    return Offset(rotatedWidth - width, rotatedHeight - height);
  }

  /// Returns an approximation of how much of the text will overflow the container bounds
  static Size calculateTextSize(
    String text,
    TextStyle style, {
    int maxLines = 1,
    double minWidth = 0,
    double maxWidth = double.infinity,
  }) {
    final TextPainter textPainter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: maxLines,
      ellipsis: '...',
    )..layout(minWidth: minWidth, maxWidth: maxWidth);
    return textPainter.size;
  }

  /// Generates a string representation of a double value with specified decimal places
  static String formatNumber(double number, int decimalPlaces) {
    if (decimalPlaces == 0) {
      return number.toInt().toString();
    }
    String formattedNumber = number.toStringAsFixed(decimalPlaces);
    if (formattedNumber.endsWith('0' * decimalPlaces)) {
      return formattedNumber.substring(0, formattedNumber.length - (decimalPlaces + 1));
    } else {
      while (formattedNumber.endsWith('0')) {
        formattedNumber = formattedNumber.substring(0, formattedNumber.length - 1);
      }
      if (formattedNumber.endsWith('.')) {
        formattedNumber = formattedNumber.substring(0, formattedNumber.length - 1);
      }
      return formattedNumber;
    }
  }

  /// Default format function
  static String defaultFormatValue(double value, int? decimalPlaces) {
    if (value % 1 == 0) {
      return value.toInt().toString();
    }
    return value.toStringAsFixed(decimalPlaces ?? 1);
  }

  /// Responsible to make the chart paint draw from right to left.
  static double getEfficientInterval(
    double axisViewSize,
    double minValue,
    double maxValue,
  ) {
    final int count = axisViewSize ~/ 50.0;
    final double interval = (maxValue - minValue) / count;
    return normalizeInterval(interval);
  }

  /// Normalizes an interval value to be more human-readable
  static double normalizeInterval(double interval) {
    if (interval == 0) {
      return 0.00001; // prevent division by zero, prefer a small reliable value
    }
    final double magnitude = log10(interval.abs()).floor();
    final double powerOfTen = pow10(magnitude);
    final double normalized = interval.abs() / powerOfTen;
    
    final List<double> intervals = [1, 2, 5, 10];
    final List<double> distances = intervals.map((i) => (normalized - i).abs()).toList();
    
    // Find minimum distance
    int minIndex = 0;
    for (int i = 1; i < distances.length; i++) {
      if (distances[i] < distances[minIndex]) {
        minIndex = i;
      }
    }
    
    final double normalized2 = intervals[minIndex];
    return powerOfTen * normalized2 * (interval < 0.0 ? -1.0 : 1.0);
  }

  /// Generates TextStyle from context and input style
  static TextStyle getThemeAwareTextStyle(BuildContext context, TextStyle? textStyle) {
    final ThemeData theme = Theme.of(context);
    TextStyle effectiveTextStyle = textStyle ?? const TextStyle();
    
    if (effectiveTextStyle.fontSize == null) {
      effectiveTextStyle = effectiveTextStyle.copyWith(
        fontSize: 12,
      );
    }
    
    if (effectiveTextStyle.color == null) {
      effectiveTextStyle = effectiveTextStyle.copyWith(
        color: theme.textTheme.bodyMedium?.color ?? Colors.black87,
      );
    }
    
    // PATCHED: Removed boldTextOverride which causes compilation errors
    // Original code:
    // if (MediaQuery.boldTextOverride(context)) {
    //   effectiveTextStyle = effectiveTextStyle.copyWith(
    //     fontWeight: FontWeight.bold,
    //   );
    // }
    
    return effectiveTextStyle;
  }

  /// Finds the best initial interval value
  static double getBestInitialIntervalValue(
    double min,
    double max,
    double interval, {
    bool baseline = false,
  }) {
    if (interval == 0) {
      return min;
    }

    final orderOfMagnitude = log10(interval).floor();
    final base = pow10(orderOfMagnitude);

    if (baseline && min <= 0 && max >= 0) {
      double result = 0;
      final count = (0 - min) ~/ interval;
      result = 0 - (count * interval);
      return result;
    }

    final firstPoint = min - (min % interval);
    if (firstPoint.isNaN) {
      return min;
    }
    if (firstPoint <= min) {
      return firstPoint;
    } else {
      return firstPoint - interval;
    }
  }
  
  /// Helper function for base-10 logarithm
  static double log10(double x) {
    return x <= 0.0 ? 0.0 : (log(x) / log(10));
  }
  
  /// Helper function for power of 10
  static double pow10(double exponent) {
    return pow(10, exponent);
  }
  
  /// Helper function for natural logarithm
  static double log(double x) {
    return math.log(x);
  }
  
  /// Helper function for exponentiation
  static double pow(num x, num exponent) {
    return math.pow(x, exponent) as double;
  }
}

// Adding the missing math import
import 'dart:math' as math;