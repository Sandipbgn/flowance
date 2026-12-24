import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/repositories/income_repository.dart';
import '../../core/repositories/transfer_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/export_service.dart';
import '../../core/services/preferences_service.dart';
import '../../core/services/sync_service.dart';
import 'profile_sheets.dart';

// Account-level flows shared by the profile page and the signed-in devices page.

/// Wipes this phone (data, preferences, session) and lands on the login page.
/// Throws if the wipe fails so the caller can show "Could not sign out".
Future<void> wipeAndGoToLogin(BuildContext context) async {
  final syncService = context.read<SyncService>();
  final preferences = context.read<PreferencesService>();
  final authService = context.read<AuthService>();
  final nav = Navigator.of(context);
  // The user has already seen the unsynced-changes warning (or there are none): do not push again.
  await syncService.clearLocalData(pushFirst: false);
  await preferences.reset();
  await authService.logout();
  nav.pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
}

/// Signing out wipes this phone's data, so changes that never reached the server must be flagged first.
/// [onBusy] lets the caller show a spinner while syncing / signing out.
Future<void> confirmSignOut(BuildContext context, {ValueChanged<bool>? onBusy, String? note}) async {
  final engine = context.read<SyncEngine>();
  final st = engine.status.value;
  final unsynced = st.pending + st.failed;
  final choice = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(unsynced == 0 ? 'Sign out?' : 'Unsynced changes'),
      content: Text(unsynced == 0
          ? 'Sign out of Flowance on this device? Everything is synced; your account and data stay safe on the server.'
          : '${note == null ? '' : '$note\n\n'}$unsynced change${unsynced == 1 ? ' has' : 's have'} not synced and will be lost if you sign out now.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, 'cancel'), child: const Text('Cancel')),
        if (unsynced > 0) TextButton(onPressed: () => Navigator.pop(c, 'sync'), child: const Text('Sync first')),
        TextButton(
          onPressed: () => Navigator.pop(c, 'out'),
          child: Text(unsynced > 0 ? 'Sign out anyway' : 'Sign out', style: TextStyle(color: AppTheme.money(c, income: false))),
        ),
      ],
    ),
  );
  if (!context.mounted) return;
  Future<void> out() async {
    onBusy?.call(true);
    try {
      await wipeAndGoToLogin(context);
    } catch (_) {
      onBusy?.call(false);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not sign out. Try again.')));
      }
    }
  }

  if (choice == 'out') return out();
  if (choice != 'sync') return;
  onBusy?.call(true);
  // ponytail: fixed 15 s cap; offline just times out into the warning again.
  await engine.syncNow().timeout(const Duration(seconds: 15), onTimeout: () {});
  onBusy?.call(false);
  if (!context.mounted) return;
  final after = engine.status.value;
  if (after.pending + after.failed == 0) return out();
  await confirmSignOut(context, onBusy: onBusy, note: 'Could not finish syncing. Are you online?');
}

void showDeleteAccount(BuildContext context) {
  final st = context.read<SyncEngine>().status.value;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => DeleteAccountDialog(unsynced: st.pending + st.failed),
  );
}

Future<void> changePasswordFlow(BuildContext context) async {
  final auth = context.read<AuthService>();
  final nav = Navigator.of(context);
  // Signing out wipes this phone: push what is waiting first, and warn if it cannot be pushed.
  final engine = context.read<SyncEngine>();
  if (engine.status.value.pending + engine.status.value.failed > 0) {
    await engine.syncNow().timeout(const Duration(seconds: 10), onTimeout: () {});
    final st = engine.status.value, n = st.pending + st.failed;
    if (!context.mounted) return;
    if (n > 0) {
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Unsynced changes'),
          content: Text('$n change${n == 1 ? ' has' : 's have'} not synced and will be lost when changing your password signs you out. Connect to the internet and sync first, or continue anyway.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue anyway')),
          ],
        ),
      );
      if (go != true || !context.mounted) return;
    }
  }
  if (await showChangePasswordSheet(context) != true || !context.mounted) return;
  // The server signs every device out on a password change, so sign in again with the new one.
  await auth.logout();
  nav.pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
}

/// Shares all transactions as CSV. Returns a message to show, or null when the share sheet opened.
Future<String?> exportMyData(BuildContext context) async {
  try {
    final n = await exportTransactions(
        context.read<ExpenseRepository>(), context.read<IncomeRepository>(), context.read<TransferRepository>(), context.read<AccountRepository>());
    return n == 0 ? 'You have no transactions to export yet.' : null;
  } catch (_) {
    return 'Could not export your data. Try again.';
  }
}

class DeleteAccountDialog extends StatefulWidget {
  final int unsynced;
  const DeleteAccountDialog({super.key, this.unsynced = 0});

  @override
  State<DeleteAccountDialog> createState() => DeleteAccountDialogState();
}

class DeleteAccountDialogState extends State<DeleteAccountDialog> {
  final _passwordController = TextEditingController();
  final _typed = TextEditingController();
  bool _obscurePassword = true;
  bool _isDeleting = false;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    _typed.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final password = _passwordController.text;
    if (_typed.text.trim() != 'DELETE') {
      setState(() => _error = 'Type DELETE exactly to confirm');
      return;
    }
    if (password.isEmpty) {
      setState(() => _error = 'Enter your password to confirm');
      return;
    }

    setState(() {
      _isDeleting = true;
      _error = null;
    });

    final authService = Provider.of<AuthService>(context, listen: false);
    final syncService = Provider.of<SyncService>(context, listen: false);
    final preferences = Provider.of<PreferencesService>(context, listen: false);

    final result = await authService.deleteAccount(password);
    if (!mounted) return;

    if (result['success'] == true) {
      await syncService.clearLocalData(pushFirst: false);
      await preferences.reset();
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil(
        AppRoutes.login,
        (_) => false,
      );
      return;
    }

    setState(() {
      _isDeleting = false;
      _error = result['error']?.toString() ?? 'Could not delete account';
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        'Delete account',
        style: TextStyle(color: AppTheme.money(context, income: false)),
      ),
      content: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'This action cannot be undone. All of your data on the server—including your account, expenses, income, budgets, notifications, and settings—will be permanently deleted.',
          ),
          if (widget.unsynced > 0) ...[
            const SizedBox(height: 12),
            Text('${widget.unsynced} change${widget.unsynced == 1 ? ' has' : 's have'} not synced and will be lost.',
                style: TextStyle(color: AppTheme.money(context, income: false), fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 16),
          TextField(inputFormatters: [LengthLimitingTextInputFormatter(10)],
            controller: _typed,
            enabled: !_isDeleting,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Type DELETE to confirm'),
            onChanged: (_) => setState(() => _error = null),
          ),
          const SizedBox(height: 12),
          TextField(inputFormatters: [LengthLimitingTextInputFormatter(128)],
            controller: _passwordController,
            obscureText: _obscurePassword,
            enabled: !_isDeleting,
            decoration: InputDecoration(
              labelText: 'Password',
              errorText: _error,
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword ? Icons.visibility_off : Icons.visibility,
                ),
                onPressed: _isDeleting
                    ? null
                    : () => setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
            onSubmitted: (_) {
              if (!_isDeleting) _submit();
            },
          ),
        ],
      )),
      actions: [
        TextButton(
          onPressed: _isDeleting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _isDeleting ? null : _submit,
          child: _isDeleting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  'Delete',
                  style: TextStyle(color: AppTheme.money(context, income: false)),
                ),
        ),
      ],
    );
  }
}
