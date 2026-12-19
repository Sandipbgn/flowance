import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';

class IncomeListScreen extends StatefulWidget {
  const IncomeListScreen({super.key});

  @override
  State<IncomeListScreen> createState() => _IncomeListScreenState();
}

class _IncomeListScreenState extends State<IncomeListScreen> {
  final TextEditingController _searchController = TextEditingController();

  List<Map<String, dynamic>> _incomes = [];
  bool _isLoading = true;
  String? _errorMessage;
  String _searchQuery = '';
  String? _selectedCategory;

  @override
  void initState() {
    super.initState();
    _loadIncomes();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadIncomes() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final api = Provider.of<FinanceApi>(context, listen: false);
      final items = await api.incomes();
      items.sort((a, b) {
        final da = DateTime.tryParse('${a['date']}') ?? DateTime(1970);
        final db = DateTime.tryParse('${b['date']}') ?? DateTime(1970);
        final cmp = db.compareTo(da);
        if (cmp != 0) return cmp;
        final ca = DateTime.tryParse('${a['createdAt']}') ?? DateTime(1970);
        final cb = DateTime.tryParse('${b['createdAt']}') ?? DateTime(1970);
        return cb.compareTo(ca);
      });

      if (!mounted) return;
      final availableCategories = items
          .map((e) => '${e['category'] ?? ''}')
          .where((c) => c.isNotEmpty)
          .toSet();
      setState(() {
        _incomes = items;
        if (_selectedCategory != null &&
            !availableCategories.contains(_selectedCategory)) {
          _selectedCategory = null;
        }
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load income: $e';
        _isLoading = false;
      });
    }
  }

  Future<bool> _confirmDeleteDialog() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Income'),
        content:
            const Text('Are you sure you want to delete this income entry?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              'Delete',
              style: TextStyle(color: AppTheme.errorColor),
            ),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _deleteIncome(String id) async {
    try {
      final api = Provider.of<FinanceApi>(context, listen: false);
      await api.deleteIncome(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Income deleted')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
      await _loadIncomes();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to delete income: $e')),
      );
      await _loadIncomes();
    }
  }

  Future<void> _openAddEdit([Map<String, dynamic>? income]) async {
    await Navigator.of(context).pushNamed(
      AppRoutes.addIncome,
      arguments: income,
    );
    if (!mounted) return;
    await _loadIncomes();
  }

  double _parseAmount(dynamic raw) {
    if (raw is num) return raw.toDouble();
    return double.tryParse('$raw') ?? 0.0;
  }

  String _capitalize(String value) {
    if (value.isEmpty) return value;
    return value
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  List<String> get _categories {
    final set = _incomes
        .map((e) => '${e['category'] ?? ''}')
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    return set;
  }

  List<Map<String, dynamic>> get _filteredIncomes {
    final q = _searchQuery.trim().toLowerCase();
    return _incomes.where((item) {
      if (_selectedCategory != null && item['category'] != _selectedCategory) {
        return false;
      }
      if (q.isEmpty) return true;
      final desc = '${item['description'] ?? ''}'.toLowerCase();
      final cat = '${item['category'] ?? ''}'.toLowerCase();
      final method = '${item['receivingMethod'] ?? ''}'.toLowerCase();
      final note = '${item['note'] ?? ''}'.toLowerCase();
      return desc.contains(q) ||
          cat.contains(q) ||
          method.contains(q) ||
          note.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final filtered = _filteredIncomes;
    final total = filtered.fold<double>(
      0.0,
      (sum, item) => sum + _parseAmount(item['amount']),
    );
    final categories = _categories;

    return Scaffold(
      body: _isLoading && _incomes.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null && _incomes.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.cloud_off_outlined,
                          size: 56,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 15),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: _loadIncomes,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    // Total income header
                    Card(
                      margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _selectedCategory == null &&
                                          _searchQuery.trim().isEmpty
                                      ? 'Total Income'
                                      : 'Filtered Income',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  prefs.formatMoney(total),
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.secondaryDarkColor,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '${filtered.length} ${filtered.length == 1 ? 'entry' : 'entries'}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Search box
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      child: TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          hintText: 'Search income...',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() {
                                      _searchQuery = '';
                                    });
                                  },
                                )
                              : null,
                          isDense: true,
                        ),
                        onChanged: (value) {
                          setState(() {
                            _searchQuery = value;
                          });
                        },
                      ),
                    ),

                    // Category filter chips
                    if (categories.isNotEmpty)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        child: Row(
                          children: [
                            FilterChip(
                              label: const Text('All'),
                              selected: _selectedCategory == null,
                              onSelected: (_) {
                                setState(() {
                                  _selectedCategory = null;
                                });
                              },
                            ),
                            const SizedBox(width: 8),
                            ...categories.map(
                              (cat) => Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: FilterChip(
                                  label: Text(_capitalize(cat)),
                                  selected: _selectedCategory == cat,
                                  onSelected: (_) {
                                    setState(() {
                                      _selectedCategory =
                                          _selectedCategory == cat ? null : cat;
                                    });
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                    // List / Empty state with pull-to-refresh
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: _loadIncomes,
                        child: filtered.isEmpty
                            ? ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                children: [
                                  SizedBox(
                                    height: MediaQuery.of(context).size.height *
                                        0.38,
                                    child: Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(24),
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            const Icon(
                                              Icons.trending_up,
                                              size: 64,
                                              color: Colors.grey,
                                            ),
                                            const SizedBox(height: 16),
                                            Text(
                                              _incomes.isEmpty
                                                  ? 'No income yet'
                                                  : 'No matching income',
                                              style: const TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            Text(
                                              _incomes.isEmpty
                                                  ? 'Tap + to add your first income entry'
                                                  : 'Try adjusting your search or filter',
                                              style: const TextStyle(
                                                  color: Colors.grey),
                                              textAlign: TextAlign.center,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : ListView.builder(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.only(bottom: 88),
                                itemCount: filtered.length,
                                itemBuilder: (context, index) {
                                  final item = filtered[index];
                                  final id = '${item['id'] ?? index}';
                                  final description =
                                      '${item['description'] ?? ''}';
                                  final category =
                                      '${item['category'] ?? 'other'}';
                                  final receivingMethod =
                                      item['receivingMethod'] as String?;
                                  final amount = _parseAmount(item['amount']);
                                  final date = DateTime.tryParse(
                                          '${item['date'] ?? ''}') ??
                                      DateTime.now();

                                  return Dismissible(
                                    key: ValueKey(id),
                                    direction: DismissDirection.endToStart,
                                    background: Container(
                                      alignment: Alignment.centerRight,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 20),
                                      color: AppTheme.errorColor,
                                      child: const Icon(
                                        Icons.delete,
                                        color: Colors.white,
                                      ),
                                    ),
                                    confirmDismiss: (_) =>
                                        _confirmDeleteDialog(),
                                    onDismissed: (_) {
                                      setState(() {
                                        _incomes
                                            .removeWhere((e) => '${e['id']}' == id);
                                      });
                                      _deleteIncome(id);
                                    },
                                    child: Card(
                                      margin: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 6),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        onTap: () => _openAddEdit(item),
                                        onLongPress: () async {
                                          final confirmed =
                                              await _confirmDeleteDialog();
                                          if (!confirmed || !mounted) return;
                                          setState(() {
                                            _incomes.removeWhere(
                                                (e) => '${e['id']}' == id);
                                          });
                                          await _deleteIncome(id);
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.all(14),
                                          child: Row(
                                            children: [
                                              Container(
                                                width: 44,
                                                height: 44,
                                                decoration: BoxDecoration(
                                                  color: AppTheme.secondaryColor
                                                      .withOpacity(0.15),
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                ),
                                                child: const Icon(
                                                  Icons.trending_up,
                                                  color: AppTheme
                                                      .secondaryDarkColor,
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      description,
                                                      style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        fontSize: 15,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 6),
                                                    Wrap(
                                                      spacing: 8,
                                                      runSpacing: 4,
                                                      crossAxisAlignment:
                                                          WrapCrossAlignment
                                                              .center,
                                                      children: [
                                                        Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 8,
                                                            vertical: 2,
                                                          ),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: AppTheme
                                                                .primaryColor
                                                                .withOpacity(
                                                                    0.12),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        12),
                                                          ),
                                                          child: Text(
                                                            _capitalize(
                                                                category),
                                                            style:
                                                                const TextStyle(
                                                              fontSize: 11,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                              color: AppTheme
                                                                  .primaryColor,
                                                            ),
                                                          ),
                                                        ),
                                                        Text(
                                                          prefs
                                                              .formatDate(date),
                                                          style:
                                                              Theme.of(context)
                                                                  .textTheme
                                                                  .bodySmall,
                                                        ),
                                                        if (receivingMethod !=
                                                                null &&
                                                            receivingMethod
                                                                .isNotEmpty)
                                                          Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              const Icon(
                                                                Icons
                                                                    .account_balance_wallet_outlined,
                                                                size: 12,
                                                                color:
                                                                    Colors.grey,
                                                              ),
                                                              const SizedBox(
                                                                  width: 3),
                                                              Text(
                                                                _capitalize(
                                                                    receivingMethod),
                                                                style: Theme.of(
                                                                        context)
                                                                    .textTheme
                                                                    .bodySmall,
                                                              ),
                                                            ],
                                                          ),
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                prefs.formatMoney(amount),
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 16,
                                                  color: AppTheme
                                                      .secondaryDarkColor,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                  ],
                ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _openAddEdit(),
        backgroundColor: AppTheme.accentColor,
        child: const Icon(Icons.add),
      ),
    );
  }
}
