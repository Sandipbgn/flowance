import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/saving_goal_service.dart';
import '../../models/saving_goal_model.dart';
import '../../widgets/budget_progress_indicator.dart';

class SavingsGoalsScreen extends StatefulWidget {
  const SavingsGoalsScreen({super.key});

  @override
  _SavingsGoalsScreenState createState() => _SavingsGoalsScreenState();
}

class _SavingsGoalsScreenState extends State<SavingsGoalsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<SavingGoal> _allGoals = [];
  bool _isLoading = false;
  String? _errorMessage;

  final currencyFormatter = NumberFormat.currency(
    locale: 'en_US',
    symbol: '\$',
  );

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadSavingGoals();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadSavingGoals() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authService = Provider.of<AuthService>(context, listen: false);

      if (authService.token == null) {
        setState(() {
          _errorMessage = 'You must be logged in to view saving goals';
          _isLoading = false;
        });
        return;
      }

      final savingGoalService = Provider.of<SavingGoalService>(
        context,
        listen: false,
      );
      final goals = await savingGoalService.getSavingGoals(
        token: authService.token!,
      );

      setState(() {
        _allGoals = goals;
      });
    } catch (e) {
      setState(() {
        _errorMessage = 'Failed to load saving goals: $e';
      });
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  List<SavingGoal> get _activeGoals {
    return _allGoals.where((goal) => !goal.isAchieved).toList()
      ..sort((a, b) => a.targetDate.compareTo(b.targetDate));
  }

  List<SavingGoal> get _completedGoals {
    return _allGoals.where((goal) => goal.isAchieved).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  void _navigateToGoalDetails(String goalId) {
    context.pushNamed('savingGoalDetails', pathParameters: {'goalId': goalId});
  }

  void _navigateToCreateGoal() async {
    final result = await context.pushNamed('createSavingGoal');
    if (result != null) {
      _loadSavingGoals();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          TabBar(
            controller: _tabController,
            labelColor: Theme.of(context).primaryColor,
            unselectedLabelColor: Colors.grey,
            indicatorColor: Theme.of(context).primaryColor,
            tabs: const [Tab(text: 'ACTIVE'), Tab(text: 'COMPLETED')],
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _errorMessage != null
                    ? Center(child: Text(_errorMessage!))
                    : TabBarView(
                        controller: _tabController,
                        children: [
                          _buildGoalsList(_activeGoals, isActive: true),
                          _buildGoalsList(_completedGoals, isActive: false),
                        ],
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _navigateToCreateGoal,
        tooltip: 'Create New Saving Goal',
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildGoalsList(List<SavingGoal> goals, {required bool isActive}) {
    if (goals.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isActive ? Icons.savings : Icons.celebration,
              size: 64,
              color: Colors.grey[400],
            ),
            const SizedBox(height: 16),
            Text(
              isActive
                  ? 'No active saving goals'
                  : 'No completed saving goals yet',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.grey[600],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isActive
                  ? 'Tap + to create your first saving goal'
                  : 'Complete a goal to see it here',
              style: TextStyle(fontSize: 14, color: Colors.grey[600]),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadSavingGoals,
      child: ListView.builder(
        padding: const EdgeInsets.all(8.0),
        itemCount: goals.length,
        itemBuilder: (context, index) {
          final goal = goals[index];
          return _buildGoalCard(goal);
        },
      ),
    );
  }

  Widget _buildGoalCard(SavingGoal goal) {
    final isExpired = goal.isExpired && !goal.isAchieved;
    final daysRemaining = goal.daysRemaining;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: goal.isAchieved
              ? Colors.green
              : isExpired
                  ? Colors.red
                  : Colors.transparent,
          width: goal.isAchieved || isExpired ? 1 : 0,
        ),
      ),
      elevation: 2,
      child: InkWell(
        onTap: () => _navigateToGoalDetails(goal.id),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(context).primaryColor.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      _getIconForGoal(goal),
                      color: Theme.of(context).primaryColor,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          goal.name,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${currencyFormatter.format(goal.currentAmount)} / ${currencyFormatter.format(goal.targetAmount)}',
                          style: TextStyle(
                            fontSize: 14,
                            color: Colors.grey[700],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: goal.isAchieved
                              ? Colors.green
                              : isExpired
                                  ? Colors.red
                                  : daysRemaining <= 7
                                      ? Colors.orange
                                      : Theme.of(context).primaryColor,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          goal.isAchieved
                              ? 'Achieved'
                              : isExpired
                                  ? 'Expired'
                                  : '$daysRemaining days left',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${goal.progressPercentage.toStringAsFixed(1)}%',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: _getProgressColor(goal),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              BudgetProgressIndicator(
                spent: goal.currentAmount,
                budget: goal.targetAmount,
                showLabels: false,
                barHeight: 8,
              ),
            ],
          ),
        ),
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

  Color _getProgressColor(SavingGoal goal) {
    if (goal.isAchieved) {
      return Colors.green;
    } else if (goal.isExpired) {
      return Colors.red;
    } else if (goal.daysRemaining <= 7) {
      return Colors.orange;
    }
    return Theme.of(context).primaryColor;
  }
}
