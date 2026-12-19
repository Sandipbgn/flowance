import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';

class ManageCatalogScreen extends StatefulWidget {
  const ManageCatalogScreen({super.key});

  @override
  State<ManageCatalogScreen> createState() => _ManageCatalogScreenState();
}

class _ManageCatalogScreenState extends State<ManageCatalogScreen> {
  final TextEditingController _expenseCatController = TextEditingController();
  final TextEditingController _incomeCatController = TextEditingController();
  final TextEditingController _methodController = TextEditingController();

  List<Map<String, dynamic>> _expenseCategories = [];
  List<Map<String, dynamic>> _incomeCategories = [];
  List<Map<String, dynamic>> _paymentMethods = [];

  bool _isLoading = true;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  @override
  void dispose() {
    _expenseCatController.dispose();
    _incomeCatController.dispose();
    _methodController.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final api = Provider.of<FinanceApi>(context, listen: false);
      final results = await Future.wait([
        api.categories(type: 'expense'),
        api.categories(type: 'income'),
        api.paymentMethods(),
      ]);

      if (!mounted) return;
      setState(() {
        _expenseCategories = results[0];
        _incomeCategories = results[1];
        _paymentMethods = results[2];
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
        _errorMessage = 'Failed to load catalog: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _createCategory(String type, TextEditingController ctrl) async {
    final name = ctrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a name')),
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      final api = Provider.of<FinanceApi>(context, listen: false);
      await api.createCategory(name, type);
      if (!mounted) return;
      ctrl.clear();
      FocusScope.of(context).unfocus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added "${_capitalize(name)}"')),
      );
      await _loadCatalog();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to create category: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Future<void> _createPaymentMethod(TextEditingController ctrl) async {
    final name = ctrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a payment method name')),
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      final api = Provider.of<FinanceApi>(context, listen: false);
      await api.createPaymentMethod(name);
      if (!mounted) return;
      ctrl.clear();
      FocusScope.of(context).unfocus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added "${_capitalize(name)}"')),
      );
      await _loadCatalog();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to create payment method: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Future<void> _confirmAndDelete({
    required String id,
    required String name,
    required bool isPaymentMethod,
  }) async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              isPaymentMethod ? 'Delete Payment Method' : 'Delete Category',
            ),
            content: Text(
              'Are you sure you want to delete "${_capitalize(name)}"?',
            ),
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
        ) ??
        false;

    if (!confirmed || !mounted) return;

    try {
      final api = Provider.of<FinanceApi>(context, listen: false);
      if (isPaymentMethod) {
        await api.deletePaymentMethod(id);
      } else {
        await api.deleteCategory(id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Deleted "${_capitalize(name)}"')),
      );
      await _loadCatalog();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to delete: $e')),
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

  Widget _buildTabContent({
    required List<Map<String, dynamic>> items,
    required TextEditingController controller,
    required String hintText,
    required String emptyText,
    required VoidCallback onAdd,
    required bool isPaymentMethod,
  }) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) {
                    if (!_isSubmitting) onAdd();
                  },
                  decoration: InputDecoration(
                    hintText: hintText,
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: _isSubmitting ? null : onAdd,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.add, size: 18),
                label: const Text('Add'),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadCatalog,
            child: items.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      SizedBox(
                        height: MediaQuery.of(context).size.height * 0.45,
                        child: Center(
                          child: Text(
                            emptyText,
                            style: const TextStyle(color: Colors.grey),
                          ),
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final id = '${item['id'] ?? ''}';
                      final name = '${item['name'] ?? ''}';
                      final isDefault = item['userId'] == null;

                      return Card(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: ListTile(
                          leading: Icon(
                            isPaymentMethod
                                ? Icons.account_balance_wallet_outlined
                                : Icons.label_outline,
                            color: isDefault
                                ? Colors.grey
                                : AppTheme.primaryColor,
                          ),
                          title: Text(
                            _capitalize(name),
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                          subtitle: Text(
                            isDefault ? 'Default' : 'Custom',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          trailing: isDefault
                              ? const Tooltip(
                                  message: 'Default items cannot be deleted',
                                  child: Icon(
                                    Icons.lock_outline,
                                    color: Colors.grey,
                                  ),
                                )
                              : IconButton(
                                  tooltip: 'Delete',
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: AppTheme.errorColor,
                                  ),
                                  onPressed: () => _confirmAndDelete(
                                    id: id,
                                    name: name,
                                    isPaymentMethod: isPaymentMethod,
                                  ),
                                ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Categories & payment methods'),
          bottom: const TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.white,
            tabs: [
              Tab(text: 'Expense categories'),
              Tab(text: 'Income categories'),
              Tab(text: 'Payment methods'),
            ],
          ),
        ),
        body: _isLoading &&
                _expenseCategories.isEmpty &&
                _incomeCategories.isEmpty &&
                _paymentMethods.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : _errorMessage != null &&
                    _expenseCategories.isEmpty &&
                    _incomeCategories.isEmpty &&
                    _paymentMethods.isEmpty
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
                            onPressed: _loadCatalog,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : TabBarView(
                    children: [
                      _buildTabContent(
                        items: _expenseCategories,
                        controller: _expenseCatController,
                        hintText: 'New expense category',
                        emptyText: 'No expense categories found',
                        onAdd: () =>
                            _createCategory('expense', _expenseCatController),
                        isPaymentMethod: false,
                      ),
                      _buildTabContent(
                        items: _incomeCategories,
                        controller: _incomeCatController,
                        hintText: 'New income category',
                        emptyText: 'No income categories found',
                        onAdd: () =>
                            _createCategory('income', _incomeCatController),
                        isPaymentMethod: false,
                      ),
                      _buildTabContent(
                        items: _paymentMethods,
                        controller: _methodController,
                        hintText: 'New payment method',
                        emptyText: 'No payment methods found',
                        onAdd: () => _createPaymentMethod(_methodController),
                        isPaymentMethod: true,
                      ),
                    ],
                  ),
      ),
    );
  }
}
