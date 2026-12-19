import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../models/expense_model.dart';

class AddExpenseScreen extends StatefulWidget {
  final String? expenseId;

  const AddExpenseScreen({super.key, this.expenseId});

  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  static const List<String> _defaultPaymentMethods = [
    'cash',
    'card',
    'bank transfer',
    'mobile wallet',
  ];

  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _tagsController = TextEditingController();
  final _noteController = TextEditingController();

  DateTime _selectedDate = DateTime.now();
  ExpenseCategory _selectedCategory = ExpenseCategory.other;
  String? _selectedCustomCategory;
  String? _selectedPaymentMethod;

  List<String> _customCategories = [];
  List<String> _paymentMethods = List<String>.from(_defaultPaymentMethods);

  bool _initialized = false;
  bool _isLoading = false;
  bool _isEditing = false;
  String? _effectiveExpenseId;
  String? _errorMessage;
  Expense? _existingExpense;

  String get _selectedCategoryKey =>
      _selectedCustomCategory ?? _selectedCategory.name;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    String? id = widget.expenseId;
    if (id == null) {
      final args = ModalRoute.of(context)?.settings.arguments;
      if (args is String && args.isNotEmpty) {
        id = args;
      } else if (args is Map && args['expenseId'] is String) {
        id = args['expenseId'] as String;
      }
    }

    _effectiveExpenseId = id;
    _isEditing = id != null;
    if (_isEditing) {
      _loadExpense(id!);
    }
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    final api = Provider.of<FinanceApi>(context, listen: false);
    final enumNames = ExpenseCategory.values.map((e) => e.name).toSet();

    List<String> customCats = [];
    List<String> methods = List<String>.from(_defaultPaymentMethods);

    try {
      final rawCategories = await api.categories(type: 'expense');
      final seen = <String>{};
      for (final c in rawCategories) {
        if (c['userId'] == null) continue;
        final name = '${c['name'] ?? ''}'.trim();
        if (name.isEmpty || enumNames.contains(name)) continue;
        if (seen.add(name)) {
          customCats.add(name);
        }
      }
    } catch (_) {
      // Silently fall back to enum categories only.
    }

    try {
      final rawMethods = await api.paymentMethods();
      final names = rawMethods
          .map((m) => '${m['name'] ?? ''}'.trim())
          .where((name) => name.isNotEmpty)
          .toSet()
          .toList();
      if (names.isNotEmpty) {
        methods = names;
      }
    } catch (_) {
      // Silently fall back to default payment methods.
    }

    if (!mounted) return;
    setState(() {
      _customCategories = customCats;
      if (_selectedCustomCategory != null &&
          _selectedCustomCategory!.isNotEmpty &&
          !_customCategories.contains(_selectedCustomCategory)) {
        _customCategories.add(_selectedCustomCategory!);
      }

      _paymentMethods = methods;
      if (_selectedPaymentMethod != null &&
          _selectedPaymentMethod!.isNotEmpty &&
          !_paymentMethods.contains(_selectedPaymentMethod)) {
        _paymentMethods.add(_selectedPaymentMethod!);
      }
    });
  }

  Future<void> _loadExpense(String expenseId) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final expenseRepo =
          Provider.of<ExpenseRepository>(context, listen: false);
      final expense = await expenseRepo.getExpenseById(expenseId);

      if (!mounted) return;
      if (expense != null) {
        _existingExpense = expense;
        final method = (expense.paymentMethod != null &&
                expense.paymentMethod!.trim().isNotEmpty)
            ? expense.paymentMethod!.trim()
            : null;
        final customCat = (expense.customCategory != null &&
                expense.customCategory!.trim().isNotEmpty)
            ? expense.customCategory!.trim()
            : null;

        setState(() {
          _amountController.text = expense.amount.toString();
          _descriptionController.text = expense.description;
          _tagsController.text = expense.tags ?? '';
          _noteController.text = expense.note ?? '';
          _selectedCategory = expense.category;
          _selectedCustomCategory = customCat;
          _selectedDate = expense.date;
          _selectedPaymentMethod = method;

          if (customCat != null && !_customCategories.contains(customCat)) {
            _customCategories.add(customCat);
          }
          if (method != null && !_paymentMethods.contains(method)) {
            _paymentMethods.add(method);
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load expense: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _saveExpense() async {
    if (_formKey.currentState?.validate() != true) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final expenseRepo =
          Provider.of<ExpenseRepository>(context, listen: false);
      final amount = double.tryParse(_amountController.text.trim()) ?? 0;
      final description = _descriptionController.text.trim();
      final tagsText = _tagsController.text.trim();
      final noteText = _noteController.text.trim();

      bool success;

      if (_isEditing && _effectiveExpenseId != null) {
        final updatedExpense = await expenseRepo.updateExpense(
          Expense(
            id: _effectiveExpenseId!,
            amount: amount,
            description: description,
            category: _selectedCategory,
            customCategory: _selectedCustomCategory,
            date: _selectedDate,
            tags: tagsText.isEmpty ? null : tagsText,
            paymentMethod: _selectedPaymentMethod,
            note: noteText.isEmpty ? null : noteText,
            createdAt: _existingExpense?.createdAt ?? DateTime.now(),
            updatedAt: DateTime.now(),
          ),
        );
        success = updatedExpense != null;
      } else {
        final newExpense = await expenseRepo.createExpense(
          Expense(
            id: '',
            amount: amount,
            description: description,
            category: _selectedCategory,
            customCategory: _selectedCustomCategory,
            date: _selectedDate,
            tags: tagsText.isEmpty ? null : tagsText,
            paymentMethod: _selectedPaymentMethod,
            note: noteText.isEmpty ? null : noteText,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ),
        );
        success = newExpense != null;
      }

      if (!mounted) return;
      if (success) {
        Navigator.pop(context);
      } else {
        setState(() {
          _errorMessage =
              'Failed to ${_isEditing ? 'update' : 'create'} expense';
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Error: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _selectDate(BuildContext context) async {
    final firstDate = DateTime(2000);
    final lastDate = DateTime.now().add(const Duration(days: 1));
    final initialDate = _selectedDate.isBefore(firstDate)
        ? firstDate
        : (_selectedDate.isAfter(lastDate) ? lastDate : _selectedDate);

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (!mounted) return;
    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
      });
    }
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
  void dispose() {
    _amountController.dispose();
    _descriptionController.dispose();
    _tagsController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final categoryKeys = <String>[
      ...ExpenseCategory.values.map((e) => e.name),
      ..._customCategories,
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Expense' : 'Add Expense'),
      ),
      body: _isLoading && _isEditing && _existingExpense == null
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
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

                    // Amount Field
                    TextFormField(
                      controller: _amountController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Amount',
                        prefixIcon: Icon(Icons.payments_outlined),
                        hintText: '0.00',
                      ),
                      validator: (value) {
                        final trimmed = value?.trim() ?? '';
                        if (trimmed.isEmpty) {
                          return 'Please enter an amount';
                        }
                        final amount = double.tryParse(trimmed);
                        if (amount == null || amount <= 0) {
                          return 'Please enter a valid amount';
                        }
                        if (trimmed.contains('.') &&
                            trimmed.split('.')[1].length > 2) {
                          return 'Maximum 2 decimal places allowed';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),

                    // Description Field
                    TextFormField(
                      controller: _descriptionController,
                      decoration: const InputDecoration(
                        labelText: 'Description',
                        prefixIcon: Icon(Icons.description),
                        hintText: 'What was this expense for?',
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Please enter a description';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),

                    // Category Field (enum + custom categories)
                    DropdownButtonFormField<String>(
                      value: categoryKeys.contains(_selectedCategoryKey)
                          ? _selectedCategoryKey
                          : ExpenseCategory.other.name,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        prefixIcon: Icon(Icons.category),
                      ),
                      items: categoryKeys.map((key) {
                        return DropdownMenuItem<String>(
                          value: key,
                          child: Text(_capitalize(key)),
                        );
                      }).toList(),
                      onChanged: (value) {
                        if (value == null) return;
                        ExpenseCategory? matched;
                        for (final c in ExpenseCategory.values) {
                          if (c.name == value) {
                            matched = c;
                            break;
                          }
                        }
                        setState(() {
                          if (matched != null) {
                            _selectedCategory = matched;
                            _selectedCustomCategory = null;
                          } else {
                            _selectedCategory = ExpenseCategory.other;
                            _selectedCustomCategory = value;
                          }
                        });
                      },
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Please select a category';
                        }
                        return null;
                      },
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () async {
                          await Navigator.of(context)
                              .pushNamed(AppRoutes.manageCatalog);
                          if (!mounted) return;
                          await _loadCatalog();
                        },
                        child: const Text('Manage categories'),
                      ),
                    ),

                    // Date Field
                    InkWell(
                      onTap: () => _selectDate(context),
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Date',
                          prefixIcon: Icon(Icons.calendar_today),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(prefs.formatDate(_selectedDate)),
                            const Icon(Icons.arrow_drop_down),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Payment Method Field (optional)
                    DropdownButtonFormField<String?>(
                      value: _selectedPaymentMethod,
                      decoration: const InputDecoration(
                        labelText: 'Payment method (optional)',
                        prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('None'),
                        ),
                        ..._paymentMethods.map(
                          (method) => DropdownMenuItem<String?>(
                            value: method,
                            child: Text(_capitalize(method)),
                          ),
                        ),
                      ],
                      onChanged: (value) {
                        setState(() {
                          _selectedPaymentMethod = value;
                        });
                      },
                    ),
                    const SizedBox(height: 16),

                    // Tags Field
                    TextFormField(
                      controller: _tagsController,
                      decoration: const InputDecoration(
                        labelText: 'Tags (optional)',
                        prefixIcon: Icon(Icons.tag),
                        hintText: 'e.g., groceries, bills, vacation',
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Note Field (optional)
                    TextFormField(
                      controller: _noteController,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Note (optional)',
                        prefixIcon: Icon(Icons.note_outlined),
                        hintText: 'Additional details...',
                      ),
                    ),
                    const SizedBox(height: 32),

                    // Save Button
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _isLoading ? null : _saveExpense,
                        child: _isLoading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.0,
                                ),
                              )
                            : Text(
                                _isEditing ? 'Update Expense' : 'Add Expense'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
