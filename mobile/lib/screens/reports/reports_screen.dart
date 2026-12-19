import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen>
    with AutomaticKeepAliveClientMixin {
  static const List<Color> _expensePalette = [
    AppTheme.foodColor,
    AppTheme.transportColor,
    AppTheme.housingColor,
    AppTheme.utilityColor,
    AppTheme.entertainmentColor,
    AppTheme.healthcareColor,
    AppTheme.primaryColor,
    AppTheme.otherColor,
  ];

  static const List<Color> _incomePalette = [
    AppTheme.secondaryColor,
    AppTheme.primaryColor,
    AppTheme.healthcareColor,
    AppTheme.transportColor,
    AppTheme.housingColor,
    AppTheme.utilityColor,
  ];

  String _period = 'monthly';
  DateTime _refDate = DateTime.now();
  bool _isLoading = true;
  String? _errorMessage;
  Map<String, dynamic>? _report;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadReport();
  }

  Future<void> _loadReport() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final api = context.read<FinanceApi>();
      final result = await api.report(_period, date: _refDate);
      if (!mounted) return;
      setState(() {
        _report = result;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e is ApiException
            ? e.message
            : 'Failed to load report. Please check your connection.';
        _isLoading = false;
      });
    }
  }

  void _shiftPeriod(int delta) {
    final d = _refDate;
    final DateTime next;
    switch (_period) {
      case 'daily':
        next = DateTime(d.year, d.month, d.day + delta);
        break;
      case 'weekly':
        next = DateTime(d.year, d.month, d.day + (delta * 7));
        break;
      case 'yearly':
        final maxDay = DateTime(d.year + delta, d.month + 1, 0).day;
        next = DateTime(d.year + delta, d.month, math.min(d.day, maxDay));
        break;
      case 'monthly':
      default:
        final firstOfTarget = DateTime(d.year, d.month + delta, 1);
        final maxDay =
            DateTime(firstOfTarget.year, firstOfTarget.month + 1, 0).day;
        next = DateTime(
          firstOfTarget.year,
          firstOfTarget.month,
          math.min(d.day, maxDay),
        );
        break;
    }

    setState(() {
      _refDate = next;
    });
    _loadReport();
  }

  double _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0.0;
    return 0.0;
  }

  double? _asNullableDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  String _formatCategory(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'Other';
    final s = raw.trim();
    return s[0].toUpperCase() + s.substring(1);
  }

  String _formatRange(PreferencesService prefs, Map<String, dynamic>? range) {
    final startRaw = range?['start']?.toString();
    final endRaw = range?['end']?.toString();
    if (startRaw != null && endRaw != null) {
      final startDt = DateTime.tryParse(startRaw);
      final endDt = DateTime.tryParse(endRaw);
      final startStr = startDt != null ? prefs.formatDate(startDt) : startRaw;
      final endStr = endDt != null ? prefs.formatDate(endDt) : endRaw;
      return startStr == endStr ? startStr : '$startStr – $endStr';
    }
    switch (_period) {
      case 'yearly':
        return '${_refDate.year}';
      case 'monthly':
        return DateFormat('MMMM yyyy').format(_refDate);
      default:
        return prefs.formatDate(_refDate);
    }
  }

  String _formatBucketLabel(String key) {
    if (key.length == 7) {
      final parsed = DateTime.tryParse('$key-01');
      if (parsed != null) return DateFormat('MMM').format(parsed);
    }
    if (key.length >= 10) {
      final parsed = DateTime.tryParse(key.substring(0, 10));
      if (parsed != null) return DateFormat('M/d').format(parsed);
    }
    return key;
  }

  String _compactNumber(double value) {
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
    return value.toStringAsFixed(0);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final prefs = context.watch<PreferencesService>();
    final rangeLabel =
        _formatRange(prefs, _report?['range'] as Map<String, dynamic>?);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'daily', label: Text('Daily')),
                ButtonSegment(value: 'weekly', label: Text('Weekly')),
                ButtonSegment(value: 'monthly', label: Text('Monthly')),
                ButtonSegment(value: 'yearly', label: Text('Yearly')),
              ],
              selected: {_period},
              onSelectionChanged: (selection) {
                final nextPeriod = selection.first;
                if (nextPeriod == _period) return;
                setState(() {
                  _period = nextPeriod;
                });
                _loadReport();
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'Previous period',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _shiftPeriod(-1),
              ),
              Expanded(
                child: Text(
                  rangeLabel,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).textTheme.bodyLarge?.color,
                      ),
                ),
              ),
              IconButton(
                tooltip: 'Next period',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => _shiftPeriod(1),
              ),
            ],
          ),
        ),
        Expanded(
          child: _buildBody(prefs),
        ),
      ],
    );
  }

  Widget _buildBody(PreferencesService prefs) {
    if (_isLoading && _report == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_errorMessage != null && _report == null) {
      return RefreshIndicator(
        onRefresh: _loadReport,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 48),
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
                onPressed: _loadReport,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ),
          ],
        ),
      );
    }

    final report = _report ?? <String, dynamic>{};
    final totalIncome = _asDouble(report['totalIncome']);
    final totalExpenses = _asDouble(report['totalExpenses']);
    final netBalance = _asDouble(report['netBalance']);
    final series =
        (report['series'] as List? ?? []).cast<Map<String, dynamic>>();
    final expensesByCategory = (report['expensesByCategory'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final incomeByCategory = (report['incomeByCategory'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final previous = report['previous'] as Map<String, dynamic>?;

    final isEmpty = totalIncome == 0 &&
        totalExpenses == 0 &&
        series.isEmpty &&
        expensesByCategory.isEmpty &&
        incomeByCategory.isEmpty;

    return RefreshIndicator(
      onRefresh: _loadReport,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: LinearProgressIndicator(minHeight: 2),
            ),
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
                        onPressed: _loadReport,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          _buildTotalsRow(prefs, totalIncome, totalExpenses, netBalance),
          if (isEmpty) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    const Icon(Icons.bar_chart, size: 40, color: Colors.grey),
                    const SizedBox(height: 8),
                    Text(
                      'No activity recorded for this period',
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (previous != null) ...[
            const SizedBox(height: 12),
            _buildPreviousComparisonCard(
              prefs: prefs,
              totalIncome: totalIncome,
              totalExpenses: totalExpenses,
              netBalance: netBalance,
              previous: previous,
            ),
          ],
          const SizedBox(height: 12),
          _buildSeriesChartCard(prefs, series),
          const SizedBox(height: 12),
          _buildCategoryListCard(
            prefs: prefs,
            title: 'Expenses by category',
            emptyMessage: 'No expenses in this period.',
            items: expensesByCategory,
            palette: _expensePalette,
          ),
          const SizedBox(height: 12),
          _buildCategoryListCard(
            prefs: prefs,
            title: 'Income by category',
            emptyMessage: 'No income in this period.',
            items: incomeByCategory,
            palette: _incomePalette,
          ),
        ],
      ),
    );
  }

  Widget _buildTotalsRow(
    PreferencesService prefs,
    double totalIncome,
    double totalExpenses,
    double netBalance,
  ) {
    return Row(
      children: [
        Expanded(
          child: _ReportTotalCard(
            label: 'Income',
            value: prefs.formatMoney(totalIncome),
            color: AppTheme.secondaryDarkColor,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ReportTotalCard(
            label: 'Expenses',
            value: prefs.formatMoney(totalExpenses),
            color: AppTheme.errorColor,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ReportTotalCard(
            label: 'Net Balance',
            value: prefs.formatMoney(netBalance),
            color: netBalance >= 0
                ? AppTheme.primaryColor
                : AppTheme.errorColor,
          ),
        ),
      ],
    );
  }

  Widget _buildPreviousComparisonCard({
    required PreferencesService prefs,
    required double totalIncome,
    required double totalExpenses,
    required double netBalance,
    required Map<String, dynamic> previous,
  }) {
    final prevRange = previous['range'] as Map<String, dynamic>?;
    final prevIncome = _asDouble(previous['totalIncome']);
    final prevExpenses = _asDouble(previous['totalExpenses']);
    final prevNet = _asDouble(previous['netBalance']);
    final change = previous['change'] as Map<String, dynamic>? ?? {};

    final incomeChange = _asNullableDouble(change['income']);
    final expensesChange = _asNullableDouble(change['expenses']);
    final netChange = _asNullableDouble(change['netBalance']);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'vs previous period',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (prevRange != null)
                  Flexible(
                    child: Text(
                      _formatRange(prefs, prevRange),
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _buildComparisonRow(
              prefs: prefs,
              label: 'Income',
              previousValue: prevIncome,
              changePercent: incomeChange,
              invertSentiment: false,
            ),
            const Divider(height: 16),
            _buildComparisonRow(
              prefs: prefs,
              label: 'Expenses',
              previousValue: prevExpenses,
              changePercent: expensesChange,
              invertSentiment: true,
            ),
            const Divider(height: 16),
            _buildComparisonRow(
              prefs: prefs,
              label: 'Net Balance',
              previousValue: prevNet,
              changePercent: netChange,
              invertSentiment: false,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildComparisonRow({
    required PreferencesService prefs,
    required String label,
    required double previousValue,
    required double? changePercent,
    required bool invertSentiment,
  }) {
    final Widget badge;
    if (changePercent == null) {
      badge = Text(
        '–',
        style: Theme.of(context)
            .textTheme
            .titleMedium
            ?.copyWith(fontWeight: FontWeight.bold),
      );
    } else {
      final isUp = changePercent > 0;
      final isDown = changePercent < 0;
      final Color color;
      if (changePercent == 0) {
        color = Colors.grey;
      } else if (invertSentiment) {
        color = isUp ? AppTheme.errorColor : AppTheme.secondaryDarkColor;
      } else {
        color = isUp ? AppTheme.secondaryDarkColor : AppTheme.errorColor;
      }
      final sign = isUp ? '+' : '';
      badge = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isUp || isDown)
            Icon(
              isUp ? Icons.arrow_upward : Icons.arrow_downward,
              size: 16,
              color: color,
            ),
          const SizedBox(width: 2),
          Text(
            '$sign${changePercent.toStringAsFixed(1)}%',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(
              'Prev: ${prefs.formatMoney(previousValue)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        badge,
      ],
    );
  }

  Widget _buildSeriesChartCard(
    PreferencesService prefs,
    List<Map<String, dynamic>> series,
  ) {
    double maxVal = 0;
    for (final bucket in series) {
      maxVal = math.max(maxVal, _asDouble(bucket['income']));
      maxVal = math.max(maxVal, _asDouble(bucket['expenses']));
    }
    final chartMaxY = maxVal <= 0 ? 10.0 : maxVal * 1.2;
    final rodWidth =
        series.length > 20 ? 4.0 : (series.length > 10 ? 7.0 : 12.0);
    final labelStep = series.length > 8 ? (series.length / 6).ceil() : 1;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Income vs Expenses',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Row(
                  children: const [
                    _LegendDot(color: AppTheme.secondaryColor, label: 'Income'),
                    SizedBox(width: 10),
                    _LegendDot(color: AppTheme.errorColor, label: 'Expenses'),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (series.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    'No time series data for this period.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              )
            else
              SizedBox(
                height: 220,
                child: BarChart(
                  BarChartData(
                    alignment: BarChartAlignment.spaceAround,
                    minY: 0,
                    maxY: chartMaxY,
                    gridData: const FlGridData(
                      show: true,
                      drawVerticalLine: false,
                    ),
                    borderData: FlBorderData(show: false),
                    barTouchData: BarTouchData(
                      enabled: true,
                      touchTooltipData: BarTouchTooltipData(
                        getTooltipItem: (group, groupIndex, rod, rodIndex) {
                          final key = series[groupIndex]['key']?.toString() ?? '';
                          final kind = rodIndex == 0 ? 'Income' : 'Expenses';
                          return BarTooltipItem(
                            '${_formatBucketLabel(key)} • $kind\n${prefs.formatMoney(rod.toY)}',
                            const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          );
                        },
                      ),
                    ),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 44,
                          getTitlesWidget: (value, meta) => Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Text(
                              _compactNumber(value),
                              textAlign: TextAlign.right,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 28,
                          interval: 1,
                          getTitlesWidget: (value, meta) {
                            final idx = value.toInt();
                            if (idx < 0 || idx >= series.length) {
                              return const SizedBox.shrink();
                            }
                            if (idx % labelStep != 0 &&
                                idx != series.length - 1) {
                              return const SizedBox.shrink();
                            }
                            final key = series[idx]['key']?.toString() ?? '';
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                _formatBucketLabel(key),
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    barGroups: List.generate(series.length, (i) {
                      final bucket = series[i];
                      return BarChartGroupData(
                        x: i,
                        barsSpace: 3,
                        barRods: [
                          BarChartRodData(
                            toY: _asDouble(bucket['income']),
                            color: AppTheme.secondaryColor,
                            width: rodWidth,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          BarChartRodData(
                            toY: _asDouble(bucket['expenses']),
                            color: AppTheme.errorColor,
                            width: rodWidth,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ],
                      );
                    }),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryListCard({
    required PreferencesService prefs,
    required String title,
    required String emptyMessage,
    required List<Map<String, dynamic>> items,
    required List<Color> palette,
  }) {
    final validItems =
        items.where((item) => _asDouble(item['total']) > 0).toList();
    final grandTotal = validItems.fold<double>(
        0.0, (sum, item) => sum + _asDouble(item['total']));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            if (validItems.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: Text(
                    emptyMessage,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              )
            else
              ...List.generate(validItems.length, (i) {
                final item = validItems[i];
                final category = _formatCategory(item['category']?.toString());
                final total = _asDouble(item['total']);
                final ratio = grandTotal > 0 ? total / grandTotal : 0.0;
                final color = palette[i % palette.length];

                return Padding(
                  padding: EdgeInsets.only(
                      bottom: i == validItems.length - 1 ? 0 : 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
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
                              category,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w500),
                            ),
                          ),
                          Text(
                            '${(ratio * 100).toStringAsFixed(1)}%',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            prefs.formatMoney(total),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      LinearProgressIndicator(
                        value: ratio.clamp(0.0, 1.0),
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(3),
                        backgroundColor: Colors.grey.withOpacity(0.15),
                        color: color,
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
}

class _ReportTotalCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _ReportTotalCard({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: color,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}
