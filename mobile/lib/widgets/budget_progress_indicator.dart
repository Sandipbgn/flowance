import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class BudgetProgressIndicator extends StatelessWidget {
  final double spent;
  final double budget;
  final bool showLabels;
  final bool showPercentage;
  final double barHeight;

  const BudgetProgressIndicator({
    super.key,
    required this.spent,
    required this.budget,
    this.showLabels = true,
    this.showPercentage = true,
    this.barHeight = 8.0,
  });

  @override
  Widget build(BuildContext context) {
    final currencyFormatter = NumberFormat.currency(
      locale: 'en_US',
      symbol: '\$',
    );
    final percentage = budget > 0 ? (spent / budget) * 100 : 0;
    final remaining = budget - spent;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showLabels) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Spent: ${currencyFormatter.format(spent)}',
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
              Text(
                'Budget: ${currencyFormatter.format(budget)}',
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
            ],
          ),
          const SizedBox(height: 4),
        ],

        // Progress bar
        Stack(
          children: [
            // Background bar
            Container(
              height: barHeight,
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.grey[200],
                borderRadius: BorderRadius.circular(4),
              ),
            ),

            // Progress bar
            FractionallySizedBox(
              widthFactor: percentage >= 100 ? 1 : percentage / 100,
              child: Container(
                height: barHeight,
                decoration: BoxDecoration(
                  color: _getProgressColor(percentage.toDouble()),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ],
        ),

        if (showLabels && showPercentage) ...[
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${percentage.toStringAsFixed(1)}%',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: _getProgressColor(percentage.toDouble()),
                ),
              ),
              Text(
                remaining >= 0
                    ? 'Remaining: ${currencyFormatter.format(remaining)}'
                    : 'Overspent: ${currencyFormatter.format(remaining.abs())}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: remaining >= 0 ? Colors.green : Colors.red,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Color _getProgressColor(double percentage) {
    if (percentage >= 100) {
      return Colors.red;
    } else if (percentage >= 75) {
      return Colors.orange;
    } else {
      return Colors.green;
    }
  }
}
