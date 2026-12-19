import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/preferences_service.dart';
import '../../core/repositories/budget_repository.dart';
import '../../models/budget_model.dart';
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
  Budget? _existingBudget;
  double? _initialCurrentBudget;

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
      _initialCurrentBudget = (args['currentBudget'] as num?)?.toDouble();
      if (_initialCurrentBudget != null) {
        _amountController.text = _initialCurrentBudget.toString();
      }
      // If editing by id present, fetch the budget details to preserve createdAt
      if (widget.budgetId != null) {
        final budgetRepo = Provider.of<BudgetRepository>(context, listen: false);
        budgetRepo.getBudgetById(widget.budgetId!).then((b) {
          if (!mounted) return;
          if (b != null) {
            setState(() {
              _existingBudget = b;
              _selectedCategory = b.category;
              _selectedMonth = b.month;
              _selectedYear = b.year;
              _amountController.text = b.amount.toString();
            });
          }
        }).catchError((_) {});
      }
    }
  }

  Future<void> _saveBudget() async {
    if (_formKey.currentState?.validate() != true) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final budgetRepo = Provider.of<BudgetRepository>(context, listen: false);

      final amount = double.tryParse(_amountController.text) ?? 0;

      if (_isEditing && widget.budgetId != null && _existingBudget != null) {
        final updatedBudget = await budgetRepo.updateBudget(
          Budget(
            id: widget.budgetId!,
            amount: amount,
            category: _selectedCategory,
            month: _selectedMonth,
            year: _selectedYear,
            createdAt: _existingBudget!.createdAt,
            updatedAt: DateTime.now(),
          ),
        );

        if (mounted) {
          if (updatedBudget != null) {
            Navigator.pop(context);
          } else {
            setState(() {
              _errorMessage = 'Failed to update budget';
              _isLoading = false;
            });
          }
        }
        return;
      }

      final budget = await budgetRepo.createBudget(
        Budget(
          id: '',
          amount: amount,
          category: _selectedCategory,
          month: _selectedMonth,
          year: _selectedYear,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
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
      if (!mounted) return;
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
    final prefs = context.watch<PreferencesService>();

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
                                  if (_existingBudget != null ||
                                      _initialCurrentBudget != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'Current: ${prefs.formatMoney(_existingBudget?.amount ?? _initialCurrentBudget ?? 0)}',
                                      style: TextStyle(
                                        color: Colors.grey[600],
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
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
                decoration: InputDecoration(
                  labelText: 'Budget Amount (${prefs.currency})',
                  prefixIcon: const Icon(Icons.payments_outlined),
                  suffixText: prefs.currency,
                  hintText: prefs.formatMoney(0),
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
