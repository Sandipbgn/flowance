import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';

/// [income] is the server JSON map when editing, null when creating.
class AddIncomeScreen extends StatefulWidget {
  final Map<String, dynamic>? income;

  const AddIncomeScreen({super.key, this.income});

  @override
  State<AddIncomeScreen> createState() => _AddIncomeScreenState();
}

class _AddIncomeScreenState extends State<AddIncomeScreen> {
  static const List<String> _defaultCategories = [
    'salary',
    'business',
    'freelance',
    'investment',
    'gift',
    'other',
  ];
  static const List<String> _defaultPaymentMethods = [
    'cash',
    'card',
    'bank transfer',
    'mobile wallet',
  ];

  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _noteController = TextEditingController();

  DateTime _selectedDate = DateTime.now();
  String _selectedCategory = 'salary';
  String? _selectedReceivingMethod;

  List<String> _categories = List<String>.from(_defaultCategories);
  List<String> _paymentMethods = List<String>.from(_defaultPaymentMethods);

  bool _isLoadingCatalog = true;
  bool _isSaving = false;

  bool get _isEditing => widget.income != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.income;
    if (existing != null) {
      final rawAmount = existing['amount'];
      if (rawAmount != null) {
        _amountController.text = '$rawAmount';
      }
      _descriptionController.text = '${existing['description'] ?? ''}';
      final existingCategory = existing['category'] as String?;
      if (existingCategory != null && existingCategory.isNotEmpty) {
        _selectedCategory = existingCategory;
        if (!_categories.contains(existingCategory)) {
          _categories.add(existingCategory);
        }
      }
      final rawDate = existing['date'];
      if (rawDate != null) {
        _selectedDate = DateTime.tryParse('$rawDate') ?? DateTime.now();
      }
      final existingMethod = existing['receivingMethod'] as String?;
      if (existingMethod != null && existingMethod.isNotEmpty) {
        _selectedReceivingMethod = existingMethod;
        if (!_paymentMethods.contains(existingMethod)) {
          _paymentMethods.add(existingMethod);
        }
      }
      _noteController.text = '${existing['note'] ?? ''}';
    }
    _loadCatalog();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _descriptionController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    final api = Provider.of<FinanceApi>(context, listen: false);
    List<String> loadedCategories = List<String>.from(_defaultCategories);
    List<String> loadedMethods = List<String>.from(_defaultPaymentMethods);

    try {
      final rawCategories = await api.categories(type: 'income');
      final names = rawCategories
          .map((c) => '${c['name'] ?? ''}'.trim())
          .where((name) => name.isNotEmpty)
          .toList();
      if (names.isNotEmpty) {
        loadedCategories = names;
      }
    } catch (_) {
      // Fall back silently to defaults if offline.
    }

    try {
      final rawMethods = await api.paymentMethods();
      final names = rawMethods
          .map((m) => '${m['name'] ?? ''}'.trim())
          .where((name) => name.isNotEmpty)
          .toList();
      if (names.isNotEmpty) {
        loadedMethods = names;
      }
    } catch (_) {
      // Fall back silently to defaults if offline.
    }

    if (!mounted) return;
    setState(() {
      _categories = loadedCategories;
      if (!_categories.contains(_selectedCategory)) {
        if (_isEditing) {
          _categories.add(_selectedCategory);
        } else if (_categories.isNotEmpty) {
          _selectedCategory = _categories.first;
        }
      }
      _paymentMethods = loadedMethods;
      if (_selectedReceivingMethod != null &&
          !_paymentMethods.contains(_selectedReceivingMethod)) {
        _paymentMethods.add(_selectedReceivingMethod!);
      }
      _isLoadingCatalog = false;
    });
  }

  Future<void> _selectDate() async {
    final firstDate = DateTime(2000);
    final lastDate = DateTime(2100);
    final initialDate = _selectedDate.isBefore(firstDate)
        ? firstDate
        : (_selectedDate.isAfter(lastDate) ? lastDate : _selectedDate);

    final picked = await showDatePicker(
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

  Future<void> _saveIncome() async {
    if (_formKey.currentState?.validate() != true) return;

    setState(() {
      _isSaving = true;
    });

    final api = Provider.of<FinanceApi>(context, listen: false);
    final amount = double.parse(_amountController.text.trim());
    final description = _descriptionController.text.trim();
    final note = _noteController.text.trim();

    try {
      if (_isEditing) {
        final id = '${widget.income!['id']}';
        final changes = <String, dynamic>{
          'amount': amount,
          'description': description,
          'category': _selectedCategory,
          'date': _selectedDate.toIso8601String().split('T').first,
          'receivingMethod': _selectedReceivingMethod,
          'note': note.isEmpty ? null : note,
        };
        await api.updateIncome(id, changes);
      } else {
        await api.createIncome(
          amount: amount,
          description: description,
          category: _selectedCategory,
          date: _selectedDate,
          receivingMethod: _selectedReceivingMethod,
          note: note.isEmpty ? null : note,
        );
      }

      if (!mounted) return;
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save income: $e')),
      );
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
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Income' : 'Add Income'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_isLoadingCatalog) const LinearProgressIndicator(minHeight: 2),
              if (_isLoadingCatalog) const SizedBox(height: 12),

              // Amount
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
                  final parsed = double.tryParse(trimmed);
                  if (parsed == null || parsed <= 0) {
                    return 'Please enter an amount greater than 0';
                  }
                  if (trimmed.contains('.') &&
                      trimmed.split('.')[1].length > 2) {
                    return 'Maximum 2 decimal places allowed';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),

              // Description
              TextFormField(
                controller: _descriptionController,
                decoration: const InputDecoration(
                  labelText: 'Description',
                  prefixIcon: Icon(Icons.description_outlined),
                  hintText: 'Where did this income come from?',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Please enter a description';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),

              // Category
              DropdownButtonFormField<String>(
                value: _selectedCategory,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  prefixIcon: Icon(Icons.category_outlined),
                ),
                items: _categories
                    .map(
                      (cat) => DropdownMenuItem<String>(
                        value: cat,
                        child: Text(_capitalize(cat)),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      _selectedCategory = value;
                    });
                  }
                },
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please select a category';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),

              // Date
              InkWell(
                onTap: _selectDate,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Date',
                    prefixIcon: Icon(Icons.calendar_today_outlined),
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

              // Receiving method (optional)
              DropdownButtonFormField<String?>(
                value: _selectedReceivingMethod,
                decoration: const InputDecoration(
                  labelText: 'Receiving method (optional)',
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
                    _selectedReceivingMethod = value;
                  });
                },
              ),
              const SizedBox(height: 16),

              // Note (optional)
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

              // Save button
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveIncome,
                  child: _isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.0,
                          ),
                        )
                      : Text(_isEditing ? 'Update Income' : 'Add Income'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
