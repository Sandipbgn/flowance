import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/saving_goal_service.dart';

class CreateSavingGoalScreen extends StatefulWidget {
  const CreateSavingGoalScreen({super.key});

  @override
  _CreateSavingGoalScreenState createState() => _CreateSavingGoalScreenState();
}

class _CreateSavingGoalScreenState extends State<CreateSavingGoalScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _targetAmountController = TextEditingController();

  DateTime _selectedDate = DateTime.now().add(
    const Duration(days: 180),
  ); // Default 6 months
  String _selectedIcon = 'savings';
  double _initialAmount = 0.0;
  bool _isLoading = false;
  String? _errorMessage;

  final dateFormatter = DateFormat('MMM dd, yyyy');

  final _iconOptions = [
    {'name': 'savings', 'icon': Icons.savings, 'label': 'General Savings'},
    {'name': 'home', 'icon': Icons.home, 'label': 'Home'},
    {'name': 'car', 'icon': Icons.directions_car, 'label': 'Car'},
    {'name': 'vacation', 'icon': Icons.beach_access, 'label': 'Vacation'},
    {'name': 'education', 'icon': Icons.school, 'label': 'Education'},
    {'name': 'retirement', 'icon': Icons.elderly, 'label': 'Retirement'},
    {
      'name': 'emergency',
      'icon': Icons.health_and_safety,
      'label': 'Emergency Fund',
    },
  ];

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _targetAmountController.dispose();
    super.dispose();
  }

  Future<void> _selectDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(
        const Duration(days: 365 * 10),
      ), // 10 years into the future
    );
    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
      });
    }
  }

  Future<void> _createGoal() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authService = Provider.of<AuthService>(context, listen: false);
      final savingGoalService = Provider.of<SavingGoalService>(
        context,
        listen: false,
      );

      if (authService.token == null) {
        setState(() {
          _errorMessage = 'You must be logged in to create a goal';
          _isLoading = false;
        });
        return;
      }

      final name = _nameController.text.trim();
      final description = _descriptionController.text.trim().isEmpty
          ? null
          : _descriptionController.text.trim();
      final targetAmount = double.parse(_targetAmountController.text);

      final newGoal = await savingGoalService.createSavingGoal(
        token: authService.token!,
        name: name,
        targetAmount: targetAmount,
        targetDate: _selectedDate,
        initialAmount: _initialAmount,
        iconName: _selectedIcon,
        description: description,
      );

      if (newGoal != null) {
        if (!mounted) return;
        Navigator.pop(context, newGoal);
      } else {
        setState(() {
          _errorMessage = 'Failed to create saving goal';
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Error creating goal: $e';
      });
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create Saving Goal')),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_errorMessage != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16.0),
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(color: Colors.red),
                        ),
                      ),

                    // Goal name
                    TextFormField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: 'Goal Name',
                        prefixIcon: Icon(Icons.label_outline),
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Please enter a name for your goal';
                        }
                        return null;
                      },
                    ),

                    const SizedBox(height: 16),

                    // Goal description
                    TextFormField(
                      controller: _descriptionController,
                      decoration: const InputDecoration(
                        labelText: 'Description (Optional)',
                        prefixIcon: Icon(Icons.description_outlined),
                      ),
                      maxLines: 2,
                    ),

                    const SizedBox(height: 16),

                    // Target amount
                    TextFormField(
                      controller: _targetAmountController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Target Amount',
                        prefixIcon: Icon(Icons.attach_money),
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Please enter a target amount';
                        }
                        final amount = double.tryParse(value);
                        if (amount == null || amount <= 0) {
                          return 'Please enter a valid amount greater than zero';
                        }
                        return null;
                      },
                    ),

                    const SizedBox(height: 16),

                    // Initial amount
                    ListTile(
                      title: const Text('Initial Amount'),
                      subtitle: Text(
                        'Start with \$${_initialAmount.toStringAsFixed(2)}',
                        style: TextStyle(
                          color:
                              _initialAmount > 0 ? Colors.green : Colors.grey,
                        ),
                      ),
                      trailing: const Icon(Icons.edit),
                      onTap: () => _showInitialAmountDialog(),
                    ),

                    const SizedBox(height: 8),

                    // Target date
                    ListTile(
                      title: const Text('Target Date'),
                      subtitle: Text(dateFormatter.format(_selectedDate)),
                      trailing: const Icon(Icons.calendar_today),
                      onTap: () => _selectDate(context),
                    ),

                    const Divider(height: 32),

                    // Icon selection
                    const Text(
                      'Select Icon',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 16),

                    Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: _iconOptions.map((option) {
                        final isSelected = _selectedIcon == option['name'];
                        return GestureDetector(
                          onTap: () => setState(() {
                            _selectedIcon = option['name'].toString();
                          }),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 60,
                                height: 60,
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? Theme.of(context).primaryColor
                                      : Theme.of(
                                          context,
                                        ).primaryColor.withOpacity(0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  option['icon'] as IconData,
                                  color: isSelected
                                      ? Colors.white
                                      : Theme.of(
                                          context,
                                        ).primaryColor,
                                  size: 30,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                option['label'].toString(),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: isSelected
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),

                    const SizedBox(height: 32),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _createGoal,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        child: const Text(
                          'Create Goal',
                          style: TextStyle(fontSize: 16),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Future<void> _showInitialAmountDialog() async {
    final controller = TextEditingController(
      text: _initialAmount > 0 ? _initialAmount.toString() : '',
    );

    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Initial Amount'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Amount',
                prefixIcon: Icon(Icons.attach_money),
              ),
              autofocus: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () {
              final amount = double.tryParse(controller.text);
              if (amount != null && amount >= 0) {
                setState(() {
                  _initialAmount = amount;
                });
                Navigator.pop(context);
              }
            },
            child: const Text('SAVE'),
          ),
        ],
      ),
    );
  }
}
