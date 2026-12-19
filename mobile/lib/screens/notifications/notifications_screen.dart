import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';
import '../../core/services/preferences_service.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<Json> _notifications = [];
  bool _isLoading = true;
  bool _markingAll = false;
  final Set<String> _markingIds = {};
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadNotifications();
  }

  Future<void> _loadNotifications() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final api = context.read<FinanceApi>();
      final items = await api.notifications();
      if (!mounted) return;
      setState(() {
        _notifications = items;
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
        _errorMessage = 'Could not load notifications: $e';
        _isLoading = false;
      });
    }
  }

  bool get _hasUnread => _notifications.any((n) => n['readAt'] == null);

  Future<void> _markAllRead() async {
    if (_markingAll || !_hasUnread) return;
    setState(() => _markingAll = true);

    try {
      final api = context.read<FinanceApi>();
      await api.markAllNotificationsRead();
      if (!mounted) return;
      await _loadNotifications();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to mark all as read: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _markingAll = false);
      }
    }
  }

  Future<void> _markOneRead(Json notification) async {
    if (notification['readAt'] != null) return;
    final id = notification['id']?.toString() ?? '';
    if (id.isEmpty || _markingIds.contains(id)) return;

    setState(() => _markingIds.add(id));
    try {
      final api = context.read<FinanceApi>();
      await api.markNotificationRead(id);
      if (!mounted) return;
      setState(() {
        notification['readAt'] = DateTime.now().toIso8601String();
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to mark notification as read: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _markingIds.remove(id));
      }
    }
  }

  Color _severityColor(String? severity) {
    switch (severity) {
      case 'critical':
        return Colors.red;
      case 'warning':
        return Colors.orange;
      case 'info':
      default:
        return Colors.blue;
    }
  }

  IconData _notificationIcon(String? type, String? severity) {
    switch (type) {
      case 'budget_exceeded':
        return Icons.error_outline;
      case 'budget_near_limit':
        return Icons.warning_amber_rounded;
      case 'summary_reminder':
        return Icons.summarize_outlined;
      default:
        switch (severity) {
          case 'critical':
            return Icons.error_outline;
          case 'warning':
            return Icons.warning_amber_rounded;
          default:
            return Icons.notifications_outlined;
        }
    }
  }

  String _typeLabel(String? type) {
    switch (type) {
      case 'budget_exceeded':
        return 'Budget Exceeded';
      case 'budget_near_limit':
        return 'Budget Near Limit';
      case 'summary_reminder':
        return 'Summary Reminder';
      default:
        if (type == null || type.isEmpty) return 'Notification';
        return type
            .split('_')
            .where((w) => w.isNotEmpty)
            .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ');
    }
  }

  String _formatCreatedAt(dynamic raw, PreferencesService prefs) {
    if (raw == null) return '';
    final parsed = DateTime.tryParse(raw.toString())?.toLocal();
    if (parsed == null) return '';
    final diff = DateTime.now().difference(parsed);
    if (!diff.isNegative) {
      if (diff.inSeconds < 60) return 'Just now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
      if (diff.inHours < 24) return '${diff.inHours}h ago';
      if (diff.inDays < 7) return '${diff.inDays}d ago';
    }
    return prefs.formatDate(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          TextButton(
            onPressed: (_hasUnread && !_markingAll) ? _markAllRead : null,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white54,
            ),
            child: _markingAll
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Mark all read'),
          ),
        ],
      ),
      body: _buildBody(prefs),
    );
  }

  Widget _buildBody(PreferencesService prefs) {
    if (_isLoading && _notifications.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_errorMessage != null && _notifications.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadNotifications,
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
                onPressed: _loadNotifications,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ),
          ],
        ),
      );
    }

    if (_notifications.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadNotifications,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 100),
            const Icon(
              Icons.notifications_none,
              size: 64,
              color: Colors.grey,
            ),
            const SizedBox(height: 16),
            Text(
              'You\'re all caught up',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'New budget alerts and summary reminders will appear here.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadNotifications,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        itemCount: _notifications.length,
        itemBuilder: (context, index) {
          final item = _notifications[index];
          final isUnread = item['readAt'] == null;
          final severity = item['severity']?.toString();
          final type = item['type']?.toString();
          final message = item['message']?.toString() ?? '';
          final color = _severityColor(severity);
          final icon = _notificationIcon(type, severity);
          final timeLabel = _formatCreatedAt(item['createdAt'], prefs);

          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            color: isUnread
                ? color.withOpacity(0.06)
                : Theme.of(context).cardTheme.color,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _markOneRead(item),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      backgroundColor: color.withOpacity(0.15),
                      child: Icon(icon, color: color, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _typeLabel(type),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isUnread
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: color,
                                  ),
                                ),
                              ),
                              if (timeLabel.isNotEmpty)
                                Text(
                                  timeLabel,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            message,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight:
                                  isUnread ? FontWeight.bold : FontWeight.normal,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isUnread) ...[
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: color == Colors.blue
                                ? AppTheme.primaryColor
                                : color,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
