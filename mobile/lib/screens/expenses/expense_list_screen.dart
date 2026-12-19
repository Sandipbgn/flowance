import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/routes/app_router.dart';
import '../../models/expense_model.dart';
import '../../widgets/expense_card.dart';
import 'add_expense_screen.dart';

class ExpenseListScreen extends StatefulWidget {
  const ExpenseListScreen({super.key});

  @override
  State<ExpenseListScreen> createState() => _ExpenseListScreenState();
}

class _ExpenseListScreenState extends State<ExpenseListScreen> {
  List<Expense> _allExpenses = [];
  String? _selectedCategoryKey;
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
      final expenseRepo =
          Provider.of<ExpenseRepository>(context, listen: false);
      final expenses = await expenseRepo.getExpenses();
      if (!mounted) return;

      final availableKeys = <String>{
        ...ExpenseCategory.values.map((e) => e.name),
        ...expenses.map((e) => e.categoryKey),
      };

      setState(() {
        _allExpenses = expenses;
        if (_selectedCategoryKey != null &&
            !availableKeys.contains(_selectedCategoryKey)) {
          _selectedCategoryKey = null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load expenses: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _deleteExpense(String expenseId) async {
    setState(() {
      _allExpenses.removeWhere((e) => e.id == expenseId);
    });

    try {
      final expenseRepo =
          Provider.of<ExpenseRepository>(context, listen: false);
      final success = await expenseRepo.deleteExpense(expenseId);
      if (!mounted) return;

      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Expense deleted successfully')),
        );
        await _loadExpenses();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to delete expense')),
        );
        await _loadExpenses();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to delete expense: $e')),
      );
      await _loadExpenses();
    }
  }

  List<String> get _filterCategoryKeys {
    final enumKeys = ExpenseCategory.values.map((e) => e.name).toList();
    final enumSet = enumKeys.toSet();
    final customKeys = _allExpenses
        .map((e) => e.categoryKey)
        .where((key) => key.isNotEmpty && !enumSet.contains(key))
        .toSet()
        .toList()
      ..sort();
    return [...enumKeys, ...customKeys];
  }

  List<Expense> get _filteredExpenses {
    if (_selectedCategoryKey == null) return _allExpenses;
    return _allExpenses
        .where((e) => e.categoryKey == _selectedCategoryKey)
        .toList();
  }

  String _capitalize(String value) {
    if (value.isEmpty) return value;
    return value
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final filterKeys = _filterCategoryKeys;
    final expenses = _filteredExpenses;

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
                  selected: _selectedCategoryKey == null,
                  onSelected: (_) {
                    setState(() {
                      _selectedCategoryKey = null;
                    });
                  },
                ),
                const SizedBox(width: 8),
                ...filterKeys.map((key) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(_capitalize(key)),
                      selected: _selectedCategoryKey == key,
                      onSelected: (_) {
                        setState(() {
                          _selectedCategoryKey =
                              _selectedCategoryKey == key ? null : key;
                        });
                      },
                    ),
                  );
                }),
              ],
            ),
          ),

          // Expenses list
          Expanded(
            child: _isLoading && _allExpenses.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _errorMessage != null && _allExpenses.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.error_outline,
                                size: 56,
                                color: Colors.grey,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                _errorMessage!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.red),
                              ),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                onPressed: _loadExpenses,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadExpenses,
                        child: expenses.isEmpty
                            ? ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                children: [
                                  SizedBox(
                                    height: MediaQuery.of(context).size.height *
                                        0.5,
                                    child: Center(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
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
                                            _selectedCategoryKey == null
                                                ? 'Tap + to add your first expense'
                                                : 'No expenses in this category',
                                            style: const TextStyle(
                                                color: Colors.grey),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : ListView.builder(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.only(bottom: 80),
                                itemCount: expenses.length,
                                itemBuilder: (context, index) {
                                  final expense = expenses[index];
                                  return ExpenseCard(
                                    expense: expense,
                                    onTap: () async {
                                      await Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => AddExpenseScreen(
                                            expenseId: expense.id,
                                          ),
                                        ),
                                      );
                                      if (!mounted) return;
                                      await _loadExpenses();
                                    },
                                    onDelete: () => _deleteExpense(expense.id),
                                  );
                                },
                              ),
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          await Navigator.of(context).pushNamed(AppRoutes.addExpense);
          if (!mounted) return;
          await _loadExpenses();
        },
        backgroundColor: AppTheme.accentColor,
        child: const Icon(Icons.add),
      ),
    );
  }
}
