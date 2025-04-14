import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/expense_service.dart';
import '../../models/expense_model.dart';

class ExpenseListScreen extends StatefulWidget {
  const ExpenseListScreen({super.key});

  @override
  _ExpenseListScreenState createState() => _ExpenseListScreenState();
}

class _ExpenseListScreenState extends State<ExpenseListScreen> {
  final currencyFormatter =
      NumberFormat.currency(locale: 'en_US', symbol: '\$');
  final dateFormatter = DateFormat('MMM dd, yyyy');

  List<Expense> _expenses = [];
  ExpenseCategory? _selectedCategory;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadExpenses();
  }

  Future<void> _loadExpenses() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authService = Provider.of<AuthService>(context, listen: false);
      final expenseService =
          Provider.of<ExpenseService>(context, listen: false);

      if (authService.token != null) {
        final expenses = await expenseService.getExpenses(
          token: authService.token!,
          category: _selectedCategory,
        );

        setState(() {
          _expenses = expenses;
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Failed to load expenses: $e';
      });
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _deleteExpense(String expenseId) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authService = Provider.of<AuthService>(context, listen: false);
      final expenseService =
          Provider.of<ExpenseService>(context, listen: false);

      if (authService.token != null) {
        final success = await expenseService.deleteExpense(
          token: authService.token!,
          expenseId: expenseId,
        );

        if (success) {
          _loadExpenses();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Expense deleted successfully')),
          );
        } else {
          setState(() {
            _errorMessage = 'Failed to delete expense';
            _isLoading = false;
          });
        }
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Failed to delete expense: $e';
        _isLoading = false;
      });
    }
  }

  Color _getCategoryColor(ExpenseCategory category) {
    switch (category) {
      case ExpenseCategory.housing:
        return Colors.blue;
      case ExpenseCategory.transportation:
        return Colors.green;
      case ExpenseCategory.food:
        return Colors.orange;
      case ExpenseCategory.utilities:
        return Colors.purple;
      case ExpenseCategory.insurance:
        return Colors.teal;
      case ExpenseCategory.healthcare:
        return Colors.red;
      case ExpenseCategory.personal:
        return Colors.amber;
      case ExpenseCategory.entertainment:
        return Colors.pink;
      case ExpenseCategory.education:
        return Colors.indigo;
      case ExpenseCategory.savings:
        return Colors.cyan;
      case ExpenseCategory.debt:
        return Colors.deepOrange;
      default:
        return Colors.grey;
    }
  }

  String _getCategoryDisplay(ExpenseCategory category) {
    return category.toString().split('.').last.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          // Category filter
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const SizedBox(width: 16),
                FilterChip(
                  label: const Text('All'),
                  selected: _selectedCategory == null,
                  onSelected: (_) {
                    setState(() {
                      _selectedCategory = null;
                    });
                    _loadExpenses();
                  },
                ),
                const SizedBox(width: 8),
                ...ExpenseCategory.values.map((category) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(_getCategoryDisplay(category)),
                      selected: _selectedCategory == category,
                      onSelected: (_) {
                        setState(() {
                          _selectedCategory = category;
                        });
                        _loadExpenses();
                      },
                    ),
                  );
                }),
              ],
            ),
          ),

          // Expenses list
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _errorMessage != null
                    ? Center(
                        child: Text(_errorMessage!,
                            style: const TextStyle(color: Colors.red)))
                    : _expenses.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.receipt_long,
                                  size: 64,
                                  color: Colors.grey,
                                ),
                                const SizedBox(height: 16),
                                const Text(
                                  'No expenses yet',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _selectedCategory == null
                                      ? 'Tap + to add your first expense'
                                      : 'No expenses in this category',
                                  style: const TextStyle(color: Colors.grey),
                                ),
                              ],
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.only(bottom: 80),
                            itemCount: _expenses.length,
                            itemBuilder: (context, index) {
                              final expense = _expenses[index];
                              return Dismissible(
                                key: Key(expense.id),
                                direction: DismissDirection.endToStart,
                                background: Container(
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 20),
                                  color: Colors.red,
                                  child: const Icon(
                                    Icons.delete,
                                    color: Colors.white,
                                  ),
                                ),
                                confirmDismiss: (direction) async {
                                  return await showDialog(
                                    context: context,
                                    builder: (BuildContext context) {
                                      return AlertDialog(
                                        title: const Text('Delete Expense'),
                                        content: const Text(
                                            'Are you sure you want to delete this expense?'),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.of(context)
                                                    .pop(false),
                                            child: const Text('Cancel'),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.of(context).pop(true),
                                            child: const Text('Delete',
                                                style: TextStyle(
                                                    color: Colors.red)),
                                          ),
                                        ],
                                      );
                                    },
                                  );
                                },
                                onDismissed: (direction) {
                                  _deleteExpense(expense.id);
                                },
                                child: Card(
                                  margin: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 8),
                                  child: ListTile(
                                    onTap: () {
                                      Navigator.of(context)
                                          .pushNamed(
                                            AppRoutes.editExpense,
                                            arguments: expense.id,
                                          )
                                          .then((_) => _loadExpenses());
                                    },
                                    leading: CircleAvatar(
                                      backgroundColor:
                                          _getCategoryColor(expense.category),
                                      child: const Icon(Icons.receipt,
                                          color: Colors.white),
                                    ),
                                    title: Text(expense.description),
                                    subtitle: Text(
                                        dateFormatter.format(expense.date)),
                                    trailing: Text(
                                      currencyFormatter.format(expense.amount),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          Navigator.of(context)
              .pushNamed(AppRoutes.addExpense)
              .then((_) => _loadExpenses());
        },
        backgroundColor: AppTheme.accentColor,
        child: const Icon(Icons.add),
      ),
    );
  }
}
