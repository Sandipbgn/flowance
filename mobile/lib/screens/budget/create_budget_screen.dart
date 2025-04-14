import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/budget_service.dart';
import '../../models/expense_model.dart';

class CreateBudgetScreen extends StatefulWidget {
  final String? budgetId;

  const CreateBudgetScreen({super.key, this.budgetId});

  @override
  _CreateBudgetScreenState createState() => _CreateBudgetScreenState();
}

class _CreateBudgetScreenState extends State<CreateBudgetScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();

  ExpenseCategory _selectedCategory = ExpenseCategory.other;
  int _selectedMonth = DateTime.now().month;
  int _selectedYear = DateTime.now().year;
  bool _isLoading = false;
  String? _errorMessage;
  bool _isEditing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // Check if we have arguments for editing
    final args = ModalRoute.of(context)?.settings.arguments;

    if (args != null && args is Map<String, dynamic>) {
      _isEditing = true;
      _selectedCategory = args['category'] as ExpenseCategory;
      _selectedMonth = args['month'] as int;
      _selectedYear = args['year'] as int;
      _amountController.text = (args['currentBudget'] as double).toString();
    }
  }

  Future<void> _saveBudget() async {
    if (_formKey.currentState?.validate() != true) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authService = Provider.of<AuthService>(context, listen: false);
      final budgetService = Provider.of<BudgetService>(context, listen: false);

      if (authService.token == null) {
        setState(() {
          _errorMessage = 'You must be logged in to create a budget';
          _isLoading = false;
        });
        return;
      }

      final amount = double.tryParse(_amountController.text) ?? 0;

      final budget = await budgetService.createBudget(
        token: authService.token!,
        amount: amount,
        category: _selectedCategory,
        month: _selectedMonth,
        year: _selectedYear,
      );

      if (mounted) {
        if (budget != null) {
          Navigator.pop(context);
        } else {
          setState(() {
            _errorMessage = 'Failed to save budget';
            _isLoading = false;
          });
        }
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Error: $e';
        _isLoading = false;
      });
    }
  }

  String _getMonthName(int month) {
    return DateFormat('MMMM').format(DateTime(2022, month));
  }

  Future<void> _selectMonthYear(BuildContext context) async {
    final int currentYear = DateTime.now().year;
    final List<int> years =
        List.generate(5, (index) => currentYear - 2 + index);

    await showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Select Month and Year'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Month selection
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Month',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: List.generate(12, (index) {
                        final month = index + 1;
                        return ChoiceChip(
                          label: Text(
                              DateFormat('MMM').format(DateTime(2022, month))),
                          selected: _selectedMonth == month,
                          onSelected: (selected) {
                            if (selected) {
                              setState(() {
                                _selectedMonth = month;
                              });
                              Navigator.pop(context);
                            }
                          },
                        );
                      }),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // Year selection
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Year',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: years.map((year) {
                        return ChoiceChip(
                          label: Text(year.toString()),
                          selected: _selectedYear == year,
                          onSelected: (selected) {
                            if (selected) {
                              setState(() {
                                _selectedYear = year;
                              });
                              Navigator.pop(context);
                            }
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );

    // Force a rebuild after dialog is closed
    setState(() {});
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Budget' : 'Create Budget'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_errorMessage != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 16),
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red.shade200),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: TextStyle(color: Colors.red.shade700),
                  ),
                ),

              // Category selection
              if (!_isEditing) // Only show category selection for new budgets
                DropdownButtonFormField<ExpenseCategory>(
                  value: _selectedCategory,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    prefixIcon: Icon(Icons.category),
                  ),
                  items: ExpenseCategory.values.map((category) {
                    return DropdownMenuItem(
                      value: category,
                      child: Text(
                          category.toString().split('.').last.toUpperCase()),
                    );
                  }).toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() {
                        _selectedCategory = value;
                      });
                    }
                  },
                  validator: (value) {
                    if (value == null) {
                      return 'Please select a category';
                    }
                    return null;
                  },
                ),

              if (!_isEditing) const SizedBox(height: 16),

              // Month and Year selection
              if (!_isEditing) // Only show month/year selection for new budgets
                InkWell(
                  onTap: () => _selectMonthYear(context),
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Budget Period',
                      prefixIcon: Icon(Icons.calendar_today),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('${_getMonthName(_selectedMonth)} $_selectedYear'),
                        const Icon(Icons.arrow_drop_down),
                      ],
                    ),
                  ),
                ),

              if (!_isEditing) const SizedBox(height: 16),

              // Display the current category and period for editing
              if (_isEditing)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline,
                                color: AppTheme.primaryColor),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Editing budget for:',
                                    style: TextStyle(
                                      color: Colors.grey[600],
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _selectedCategory
                                        .toString()
                                        .split('.')
                                        .last
                                        .toUpperCase(),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${_getMonthName(_selectedMonth)} $_selectedYear',
                                    style: TextStyle(
                                      color: Colors.grey[600],
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),

              // Amount field
              TextFormField(
                controller: _amountController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Budget Amount',
                  prefixIcon: Icon(Icons.attach_money),
                  hintText: '0.00',
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter a budget amount';
                  }
                  final amount = double.tryParse(value);
                  if (amount == null || amount < 0) {
                    return 'Please enter a valid amount';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 32),

              // Save button
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _saveBudget,
                  child: _isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.0,
                          ),
                        )
                      : Text(_isEditing ? 'Update Budget' : 'Create Budget'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
