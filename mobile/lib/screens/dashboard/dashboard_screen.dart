import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';
import '../../core/services/sync_service.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  static const List<Color> _palette = [
    AppTheme.primaryColor,
    AppTheme.foodColor,
    AppTheme.transportColor,
    AppTheme.housingColor,
    AppTheme.utilityColor,
    AppTheme.entertainmentColor,
    AppTheme.healthcareColor,
    AppTheme.secondaryColor,
    AppTheme.otherColor,
  ];

  bool _isLoading = true;
  String? _errorMessage;
  Map<String, dynamic>? _data;

  @override
  void initState() {
    super.initState();
    _loadDashboard();
  }

  Future<void> _loadDashboard({bool syncFirst = false}) async {
    if (!mounted) return;
    setState(() {
      if (_data == null) {
        _isLoading = true;
      }
      _errorMessage = null;
    });

    try {
      if (syncFirst) {
        await context.read<SyncService>().sync();
        if (!mounted) return;
      }
      final api = context.read<FinanceApi>();
      final result = await api.dashboard();
      if (!mounted) return;
      setState(() {
        _data = result;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e is ApiException
            ? e.message
            : 'Failed to load dashboard. Please check your connection.';
        _isLoading = false;
      });
    }
  }

  Future<void> _openRoute(String routeName) async {
    await Navigator.of(context).pushNamed(routeName);
    if (!mounted) return;
    await _loadDashboard(syncFirst: true);
  }

  double _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0.0;
    return 0.0;
  }

  String _formatCategory(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'Other';
    final s = raw.trim();
    return s[0].toUpperCase() + s.substring(1);
  }

  String _formatDate(PreferencesService prefs, dynamic raw) {
    if (raw == null) return '';
    final parsed = DateTime.tryParse(raw.toString());
    if (parsed == null) return raw.toString();
    return prefs.formatDate(parsed);
  }

  Color _categoryColor(String category, int index) {
    switch (category.toLowerCase()) {
      case 'food':
        return AppTheme.foodColor;
      case 'transportation':
      case 'transport':
        return AppTheme.transportColor;
      case 'housing':
        return AppTheme.housingColor;
      case 'utilities':
        return AppTheme.utilityColor;
      case 'entertainment':
        return AppTheme.entertainmentColor;
      case 'healthcare':
        return AppTheme.healthcareColor;
      case 'savings':
        return AppTheme.secondaryColor;
      default:
        return _palette[index % _palette.length];
    }
  }

  Color _budgetColor(double percentUsed) {
    if (percentUsed >= 100) return Colors.red;
    if (percentUsed >= 80) return Colors.orange;
    return AppTheme.secondaryColor;
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();

    if (_isLoading && _data == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_errorMessage != null && _data == null) {
      return RefreshIndicator(
        onRefresh: () => _loadDashboard(syncFirst: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 80),
            const Icon(Icons.cloud_off, size: 56, color: Colors.grey),
            const SizedBox(height: 16),
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 16),
            Center(
              child: ElevatedButton.icon(
                onPressed: () => _loadDashboard(syncFirst: true),
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ),
          ],
        ),
      );
    }

    final data = _data ?? <String, dynamic>{};
    final range = data['range'] as Map<String, dynamic>?;
    final totalIncome = _asDouble(data['totalIncome']);
    final totalExpenses = _asDouble(data['totalExpenses']);
    final netBalance = _asDouble(data['netBalance']);
    final spendingByCategory =
        (data['spendingByCategory'] as List? ?? []).cast<Map<String, dynamic>>();
    final budgetUsage =
        (data['budgetUsage'] as List? ?? []).cast<Map<String, dynamic>>();
    final recentTransactions = (data['recentTransactions'] as List? ?? [])
        .cast<Map<String, dynamic>>()
        .take(10)
        .toList();

    final isEmptyDashboard = totalIncome == 0 &&
        totalExpenses == 0 &&
        spendingByCategory.isEmpty &&
        budgetUsage.isEmpty &&
        recentTransactions.isEmpty;

    return RefreshIndicator(
      onRefresh: () => _loadDashboard(syncFirst: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Material(
                color: AppTheme.errorColor.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline,
                          color: AppTheme.errorColor, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(color: AppTheme.errorColor),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _loadDashboard(syncFirst: true),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          _buildQuickActions(),
          const SizedBox(height: 16),
          _buildSummarySection(
            prefs: prefs,
            range: range,
            totalIncome: totalIncome,
            totalExpenses: totalExpenses,
            netBalance: netBalance,
          ),
          if (isEmptyDashboard) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    const Icon(Icons.account_balance_wallet_outlined,
                        size: 44, color: AppTheme.primaryColor),
                    const SizedBox(height: 10),
                    Text(
                      'No activity yet this month',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Use the quick actions above to record an expense or income.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          _buildSpendingByCategoryCard(prefs, spendingByCategory),
          const SizedBox(height: 16),
          _buildBudgetUsageCard(prefs, budgetUsage),
          const SizedBox(height: 16),
          _buildRecentTransactionsCard(prefs, recentTransactions),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildQuickActions() {
    return Row(
      children: [
        Expanded(
          child: _QuickActionButton(
            icon: Icons.remove_circle_outline,
            label: 'Add expense',
            color: AppTheme.errorColor,
            onTap: () => _openRoute(AppRoutes.addExpense),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _QuickActionButton(
            icon: Icons.add_circle_outline,
            label: 'Add income',
            color: AppTheme.secondaryColor,
            onTap: () => _openRoute(AppRoutes.addIncome),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _QuickActionButton(
            icon: Icons.savings_outlined,
            label: 'Savings goals',
            color: AppTheme.primaryColor,
            onTap: () => _openRoute(AppRoutes.savings),
          ),
        ),
      ],
    );
  }

  Widget _buildSummarySection({
    required PreferencesService prefs,
    required Map<String, dynamic>? range,
    required double totalIncome,
    required double totalExpenses,
    required double netBalance,
  }) {
    final startStr = _formatDate(prefs, range?['start']);
    final endStr = _formatDate(prefs, range?['end']);
    final rangeLabel = (startStr.isNotEmpty && endStr.isNotEmpty)
        ? '$startStr – $endStr'
        : 'Current month';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Monthly Overview',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              rangeLabel,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: (netBalance >= 0
                          ? AppTheme.primaryColor
                          : AppTheme.errorColor)
                      .withOpacity(0.12),
                  child: Icon(
                    Icons.account_balance_wallet,
                    color: netBalance >= 0
                        ? AppTheme.primaryColor
                        : AppTheme.errorColor,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Net Balance',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        prefs.formatMoney(netBalance),
                        style: Theme.of(context)
                            .textTheme
                            .displaySmall
                            ?.copyWith(
                              color: netBalance >= 0
                                  ? AppTheme.secondaryDarkColor
                                  : AppTheme.errorColor,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _SummaryMiniCard(
                label: 'Income',
                value: prefs.formatMoney(totalIncome),
                icon: Icons.trending_up,
                color: AppTheme.secondaryColor,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SummaryMiniCard(
                label: 'Expenses',
                value: prefs.formatMoney(totalExpenses),
                icon: Icons.trending_down,
                color: AppTheme.errorColor,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSpendingByCategoryCard(
    PreferencesService prefs,
    List<Map<String, dynamic>> items,
  ) {
    final validItems =
        items.where((item) => _asDouble(item['total']) > 0).toList();
    final total = validItems.fold<double>(
        0.0, (sum, item) => sum + _asDouble(item['total']));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Spending by category',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (validItems.isEmpty || total <= 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Text(
                    'No spending recorded for this month.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              )
            else ...[
              SizedBox(
                height: 190,
                child: PieChart(
                  PieChartData(
                    sectionsSpace: 2,
                    centerSpaceRadius: 38,
                    sections: List.generate(validItems.length, (i) {
                      final item = validItems[i];
                      final category = (item['category'] ?? 'other').toString();
                      final value = _asDouble(item['total']);
                      final pct = (value / total) * 100;
                      return PieChartSectionData(
                        color: _categoryColor(category, i),
                        value: value,
                        radius: 62,
                        title: pct >= 6 ? '${pct.toStringAsFixed(0)}%' : '',
                        titleStyle: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      );
                    }),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              ...List.generate(validItems.length, (i) {
                final item = validItems[i];
                final category = (item['category'] ?? 'other').toString();
                final value = _asDouble(item['total']);
                final pct = (value / total) * 100;
                final color = _categoryColor(category, i);
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _formatCategory(category),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        '${pct.toStringAsFixed(1)}%',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        prefs.formatMoney(value),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBudgetUsageCard(
    PreferencesService prefs,
    List<Map<String, dynamic>> budgets,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Budget usage',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (budgets.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: Text(
                    'No budgets set for this month.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              )
            else
              ...List.generate(budgets.length, (i) {
                final b = budgets[i];
                final rawCategory = b['category'] as String?;
                final label = rawCategory == null
                    ? 'Overall Budget'
                    : _formatCategory(rawCategory);
                final amount = _asDouble(b['amount']);
                final spent = _asDouble(b['spent']);
                final remaining = _asDouble(b['remaining']);
                final percentUsed = _asDouble(b['percentUsed']);
                final barColor = _budgetColor(percentUsed);
                final progress = (percentUsed / 100).clamp(0.0, 1.0);

                return Padding(
                  padding: EdgeInsets.only(
                      bottom: i == budgets.length - 1 ? 0 : 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          Text(
                            '${percentUsed.toStringAsFixed(0)}%',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: barColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: progress,
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(4),
                        backgroundColor: Colors.grey.withOpacity(0.2),
                        color: barColor,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '${prefs.formatMoney(spent)} / ${prefs.formatMoney(amount)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          Text(
                            remaining < 0
                                ? 'Over by ${prefs.formatMoney(remaining.abs())}'
                                : '${prefs.formatMoney(remaining)} left',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: remaining < 0
                                      ? Colors.red
                                      : AppTheme.secondaryDarkColor,
                                ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentTransactionsCard(
    PreferencesService prefs,
    List<Map<String, dynamic>> transactions,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Recent transactions',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            if (transactions.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: Text(
                    'No recent transactions.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              )
            else
              ...List.generate(transactions.length, (i) {
                final tx = transactions[i];
                final isIncome = tx['type'] == 'income';
                final amount = _asDouble(tx['amount']).abs();
                final category = _formatCategory(tx['category']?.toString());
                final rawDesc = tx['description']?.toString().trim();
                final title =
                    (rawDesc != null && rawDesc.isNotEmpty) ? rawDesc : category;
                final dateText = _formatDate(prefs, tx['date']);
                final color =
                    isIncome ? AppTheme.secondaryDarkColor : AppTheme.errorColor;

                return Column(
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: color.withOpacity(0.12),
                        child: Icon(
                          isIncome ? Icons.trending_up : Icons.receipt_long,
                          color: color,
                          size: 20,
                        ),
                      ),
                      title: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        dateText.isNotEmpty
                            ? '$category • $dateText'
                            : category,
                      ),
                      trailing: Text(
                        '${isIncome ? '+' : '-'}${prefs.formatMoney(amount)}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: color,
                        ),
                      ),
                    ),
                    if (i < transactions.length - 1) const Divider(height: 1),
                  ],
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _QuickActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).textTheme.bodyLarge?.color,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryMiniCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _SummaryMiniCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: color.withOpacity(0.12),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).textTheme.bodyLarge?.color,
                        ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
