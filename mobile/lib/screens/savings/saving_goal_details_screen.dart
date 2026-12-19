import 'package:flutter/material.dart';
import '../../core/services/preferences_service.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/routes/app_router.dart';
import '../../models/saving_goal_model.dart';
import '../../core/services/auth_service.dart';
import '../../core/repositories/saving_goal_repository.dart';
import '../../widgets/budget_progress_indicator.dart';

class SavingGoalDetailsScreen extends StatefulWidget {
  final String goalId;

  const SavingGoalDetailsScreen({super.key, required this.goalId});

  @override
  _SavingGoalDetailsScreenState createState() =>
      _SavingGoalDetailsScreenState();
}

class _SavingGoalDetailsScreenState extends State<SavingGoalDetailsScreen> {
  late Future<SavingGoal?> _goalFuture;
  final TextEditingController _contributionController = TextEditingController();
  final dateFormatter = DateFormat.yMMMMd();
  PreferencesService get _prefs => context.read<PreferencesService>();
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadGoal();
  }

  @override
  void dispose() {
    _contributionController.dispose();
    super.dispose();
  }

  void _loadGoal() {
    final savingGoalRepo = Provider.of<SavingGoalRepository>(context, listen: false);
    _goalFuture = savingGoalRepo.getSavingGoalById(widget.goalId);
  }

  Future<void> _contributeFunds(SavingGoal goal) async {
    if (_contributionController.text.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please enter an amount')));
      return;
    }

    try {
      double amount = double.parse(_contributionController.text);

      if (amount <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Amount must be greater than zero')),
        );
        return;
      }

      setState(() => _isLoading = true);

      final savingGoalRepo = Provider.of<SavingGoalRepository>(context, listen: false);
      await savingGoalRepo.contributeFunds(goal.id, amount);

      // Reset contribution field and reload goal
      _contributionController.clear();
      _loadGoal();

      // Show success message
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Successfully added ${_prefs.formatMoney(amount)}',
          ),
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to add funds: $e')));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _withdrawFunds(SavingGoal goal) async {
    if (_contributionController.text.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please enter an amount')));
      return;
    }

    try {
      double amount = double.parse(_contributionController.text);

      if (amount <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Amount must be greater than zero')),
        );
        return;
      }

      if (amount > goal.currentAmount) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cannot withdraw more than ${_prefs.formatMoney(goal.currentAmount)}',
            ),
          ),
        );
        return;
      }

      setState(() => _isLoading = true);

      final savingGoalRepo = Provider.of<SavingGoalRepository>(context, listen: false);
      await savingGoalRepo.withdrawFunds(goal.id, amount);

      // Reset contribution field and reload goal
      _contributionController.clear();
      _loadGoal();

      // Show success message
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Successfully withdrew ${_prefs.formatMoney(amount)}',
          ),
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to withdraw funds: $e')));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _confirmDeleteGoal(SavingGoal goal) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Goal'),
        content: Text('Are you sure you want to delete "${goal.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'DELETE',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (result == true) {
      try {
        setState(() => _isLoading = true);
        final savingGoalRepo = Provider.of<SavingGoalRepository>(context, listen: false);
        final success = await savingGoalRepo.deleteSavingGoal(goal.id);

        if (success) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Saving goal deleted successfully')),
          );
          if (mounted) {
            Navigator.of(context).pop(true); // Return true to indicate refresh is needed
          }
        }
      } catch (e) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to delete goal: $e')));
      } finally {
        setState(() => _isLoading = false);
      }
    }
  }

  Widget _buildContributionSection(SavingGoal goal) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 0),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Add or Withdraw Funds',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _contributionController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Amount',
                prefixIcon: Icon(Icons.payments_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _isLoading ? null : () => _contributeFunds(goal),
                    style: ElevatedButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.green,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.add_circle),
                    label: const Text('ADD FUNDS'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _isLoading || goal.currentAmount <= 0
                        ? null
                        : () => _withdrawFunds(goal),
                    style: ElevatedButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.redAccent,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.remove_circle),
                    label: const Text('WITHDRAW'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Saving Goal Details'),
        actions: [
          FutureBuilder<SavingGoal?>(
            future: _goalFuture,
            builder: (context, snapshot) {
              if (snapshot.hasData && snapshot.data != null) {
                return PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'edit') {
                      // Navigate to edit screen
                      Navigator.of(context)
                          .pushNamed(
                            '${AppRoutes.savings}/${widget.goalId}/edit',
                          )
                          .then((_) => _loadGoal());
                    } else if (value == 'delete') {
                      _confirmDeleteGoal(snapshot.data!);
                    }
                  },
                  itemBuilder: (BuildContext context) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit),
                          SizedBox(width: 8),
                          Text('Edit'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete, color: Colors.red),
                          SizedBox(width: 8),
                          Text(
                            'Delete',
                            style: TextStyle(color: Colors.red),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return const SizedBox.shrink();
            },
          ),
        ],
      ),
      body: FutureBuilder<SavingGoal?>(
        future: _goalFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}'));
          }

          if (!snapshot.hasData || snapshot.data == null) {
            return const Center(child: Text('Saving goal not found'));
          }

          final goal = snapshot.data!;
          final isExpired = goal.isExpired && !goal.isAchieved;

          return SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header with goal name and icon
                  Card(
                    margin: const EdgeInsets.only(bottom: 16),
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Theme.of(
                                context,
                              ).primaryColor.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(50),
                            ),
                            child: Icon(
                              _getIconForGoal(goal),
                              color: Theme.of(context).primaryColor,
                              size: 40,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  goal.name,
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (goal.description != null &&
                                    goal.description!.isNotEmpty)
                                  Text(
                                    goal.description!,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: Colors.grey[700],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Progress and amount card
                  Card(
                    margin: const EdgeInsets.only(bottom: 16),
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Progress: ${goal.progressPercentage.toStringAsFixed(1)}%',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: goal.isAchieved
                                      ? Colors.green
                                      : isExpired
                                          ? Colors.red
                                          : Colors.black,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: goal.isAchieved
                                      ? Colors.green
                                      : isExpired
                                          ? Colors.red
                                          : goal.daysRemaining <= 7
                                              ? Colors.orange
                                              : Theme.of(context).primaryColor,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  goal.isAchieved
                                      ? 'Achieved'
                                      : isExpired
                                          ? 'Expired'
                                          : '${goal.daysRemaining} days left',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          BudgetProgressIndicator(
                            spent: goal.currentAmount,
                            budget: goal.targetAmount,
                            showLabels: false,
                            barHeight: 10,
                          ),
                          const SizedBox(height: 20),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Current Amount',
                                style: TextStyle(fontSize: 16),
                              ),
                              Text(
                                _prefs.formatMoney(goal.currentAmount),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Target Amount',
                                style: TextStyle(fontSize: 16),
                              ),
                              Text(
                                _prefs.formatMoney(goal.targetAmount),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Still Needed',
                                style: TextStyle(fontSize: 16),
                              ),
                              Text(
                                goal.isAchieved
                                    ? '\$0.00'
                                    : _prefs.formatMoney(
                                        goal.targetAmount - goal.currentAmount,
                                      ),
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: goal.isAchieved
                                      ? Colors.green
                                      : Colors.red,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Timeline card
                  Card(
                    margin: const EdgeInsets.only(bottom: 16),
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Timeline',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Created'),
                              Text(dateFormatter.format(goal.createdAt)),
                            ],
                          ),
                          const Divider(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Target Date'),
                              Text(
                                dateFormatter.format(goal.targetDate),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isExpired ? Colors.red : null,
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Last Update'),
                              Text(dateFormatter.format(goal.updatedAt)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Contribute/Withdraw section
                  if (!goal.isAchieved) _buildContributionSection(goal),

                  const SizedBox(height: 32),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  IconData _getIconForGoal(SavingGoal goal) {
    // Default icon
    if (goal.iconName == null) {
      return Icons.savings;
    }

    // Return icon based on the iconName
    switch (goal.iconName) {
      case 'home':
        return Icons.home;
      case 'car':
        return Icons.directions_car;
      case 'vacation':
        return Icons.beach_access;
      case 'education':
        return Icons.school;
      case 'retirement':
        return Icons.elderly;
      case 'emergency':
        return Icons.health_and_safety;
      default:
        return Icons.savings;
    }
  }
}
