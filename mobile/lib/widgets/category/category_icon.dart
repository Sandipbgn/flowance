import 'package:flutter/material.dart';
import '../../models/expense_model.dart';
import '../../core/constants/app_theme.dart';

class CategoryIcon extends StatelessWidget {
  final ExpenseCategory category;
  final double size;
  final Color? backgroundColor;
  final Color? iconColor;

  const CategoryIcon({
    super.key,
    required this.category,
    this.size = 40,
    this.backgroundColor,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor ?? _getCategoryColor(category),
        borderRadius: BorderRadius.circular(size / 4),
      ),
      child: Center(
        child: Icon(
          _getCategoryIcon(category),
          color: iconColor ?? Colors.white,
          size: size / 2,
        ),
      ),
    );
  }

  IconData _getCategoryIcon(ExpenseCategory category) {
    switch (category) {
      case ExpenseCategory.housing:
        return Icons.home;
      case ExpenseCategory.transportation:
        return Icons.directions_car;
      case ExpenseCategory.food:
        return Icons.restaurant;
      case ExpenseCategory.utilities:
        return Icons.power;
      case ExpenseCategory.insurance:
        return Icons.health_and_safety;
      case ExpenseCategory.healthcare:
        return Icons.medical_services;
      case ExpenseCategory.personal:
        return Icons.person;
      case ExpenseCategory.entertainment:
        return Icons.movie;
      case ExpenseCategory.education:
        return Icons.school;
      case ExpenseCategory.savings:
        return Icons.savings;
      case ExpenseCategory.debt:
        return Icons.credit_card;
      case ExpenseCategory.other:
        return Icons.category;
    }
  }

  Color _getCategoryColor(ExpenseCategory category) {
    switch (category) {
      case ExpenseCategory.housing:
        return AppTheme.housingColor;
      case ExpenseCategory.transportation:
        return AppTheme.transportColor;
      case ExpenseCategory.food:
        return AppTheme.foodColor;
      case ExpenseCategory.utilities:
        return AppTheme.utilityColor;
      case ExpenseCategory.insurance:
        return AppTheme.primaryColor;
      case ExpenseCategory.healthcare:
        return AppTheme.healthcareColor;
      case ExpenseCategory.personal:
        return AppTheme.secondaryColor;
      case ExpenseCategory.entertainment:
        return AppTheme.entertainmentColor;
      case ExpenseCategory.education:
        return AppTheme.primaryDarkColor;
      case ExpenseCategory.savings:
        return AppTheme.secondaryDarkColor;
      case ExpenseCategory.debt:
        return AppTheme.errorColor;
      case ExpenseCategory.other:
        return AppTheme.otherColor;
    }
  }
}
