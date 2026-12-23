import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/app_lock_service.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/preferences_service.dart';
import '../../core/services/sync_service.dart';
import '../../models/user_model.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/repositories/income_repository.dart';
import '../../core/repositories/transfer_repository.dart';
import '../../core/services/export_service.dart';
import '../sync/sync_screen.dart' show syncSubtitle;
import '../../widgets/settings_widgets.dart';
import '../../widgets/ui.dart';
import 'profile_logic.dart';
import 'profile_sheets.dart';

// ponytail: mirrors pubspec.yaml `version`; add package_info_plus if this drifts.
const kAppVersion = '1.0.0';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _isLoading = false;
  User? _user;

  @override
  void initState() {
    super.initState();
    _user = context.read<AuthService>().currentUser;
    _loadUserProfile();
  }

  /// Shows the saved profile at once and refreshes it in the background (works offline).
  Future<void> _loadUserProfile() async {
    final auth = context.read<AuthService>();
    if (auth.token == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pushReplacementNamed(AppRoutes.login);
      });
      return;
    }
    final user = await auth.getUserProfile() ?? auth.currentUser;
    if (mounted) setState(() => _user = user);
  }

  Future<void> _logout() async {
    final syncService = Provider.of<SyncService>(context, listen: false);
    final preferences = Provider.of<PreferencesService>(context, listen: false);
    final authService = Provider.of<AuthService>(context, listen: false);

    setState(() => _isLoading = true);
    try {
      // The user has already seen the unsynced-changes warning (or there are none): do not push again.
      await syncService.clearLocalData(pushFirst: false);
      await preferences.reset();
      await authService.logout();
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil(
        AppRoutes.login,
        (_) => false,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not sign out. Try again.')),
      );
    }
  }

  void _confirmDeleteAccount() {
    final st = context.read<SyncEngine>().status.value;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DeleteAccountDialog(unsynced: st.pending + st.failed),
    );
  }

  /// Signing out wipes this phone's data, so changes that never reached the server must be flagged first.
  Future<void> _confirmLogout({String? note}) async {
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
    if (!mounted) return;
    if (choice == 'out') return _logout();
    if (choice != 'sync') return;
    setState(() => _isLoading = true);
    // ponytail: fixed 15 s cap; offline just times out into the warning again.
    await engine.syncNow().timeout(const Duration(seconds: 15), onTimeout: () {});
    if (!mounted) return;
    setState(() => _isLoading = false);
    final after = engine.status.value;
    if (after.pending + after.failed == 0) return _logout();
    await _confirmLogout(note: 'Could not finish syncing. Are you online?');
  }

  void _toast(String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _editProfile() async {
    final saved = await showEditProfileSheet(context);
    if (!mounted || saved != true) return;
    setState(() => _user = context.read<AuthService>().currentUser);
    _toast('Profile updated');
  }

  Future<void> _changePassword() async {
    final auth = context.read<AuthService>();
    // Signing out wipes this phone: push what is waiting first, and warn if it cannot be pushed.
    final engine = context.read<SyncEngine>();
    if (engine.status.value.pending + engine.status.value.failed > 0) {
      await engine.syncNow().timeout(const Duration(seconds: 10), onTimeout: () {});
      final st = engine.status.value, n = st.pending + st.failed;
      if (!mounted) return;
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
        if (go != true || !mounted) return;
      }
    }
    if (await showChangePasswordSheet(context) != true || !mounted) return;
    // The server signs every device out on a password change, so sign in again with the new one.
    await auth.logout();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
  }

  Widget _row(IconData icon, String title, VoidCallback onTap, {Color? color, String? subtitle}) =>
      SettingsRow(icon: icon, title: title, subtitle: subtitle, onTap: onTap, color: color);

  Widget _group(String title, List<Widget> rows) => SettingsGroup(title: title, children: rows);

  bool _exporting = false;

  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final n = await exportTransactions(
          context.read<ExpenseRepository>(), context.read<IncomeRepository>(), context.read<TransferRepository>(), context.read<AccountRepository>());
      if (mounted && n == 0) _toast('You have no transactions to export yet.');
    } catch (_) {
      if (mounted) _toast('Could not export your data. Try again.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final theme = Theme.of(context);
    final red = AppTheme.money(context, income: false);
    final nav = Navigator.of(context);

    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final user = _user;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: user == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('You are not logged in'),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () => nav.pushReplacementNamed(AppRoutes.login),
                    child: const Text('Log in'),
                  ),
                ]),
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FlowCard(
                    padding: const EdgeInsets.all(18),
                    child: Row(children: [
                      Container(
                        width: 64,
                        height: 64,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: avatarColor(user.fullName), shape: BoxShape.circle),
                        child: Text(initialsOf(user.firstName, user.lastName),
                            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(user.fullName.trim(), maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.headlineSmall),
                          const SizedBox(height: 2),
                          Text(user.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                          if (user.createdAt != null) ...[
                            const SizedBox(height: 2),
                            Text('Member since ${DateFormat('MMMM yyyy').format(user.createdAt!.toLocal())}',
                                style: theme.textTheme.bodySmall),
                          ],
                        ]),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 20),
                  _group('Account', [
                    _row(Icons.person_outline, 'Edit profile', _editProfile, subtitle: 'Needs an internet connection'),
                    _row(Icons.lock_outline, 'Change password', _changePassword, subtitle: 'Needs an internet connection'),
                    _row(Icons.tune, 'Preferences', () => nav.pushNamed(AppRoutes.preferences)),
                    _row(Icons.category_outlined, 'Categories & payment methods',
                        () => nav.pushNamed(AppRoutes.manageCatalog)),
                    _row(Icons.account_balance_wallet_outlined, 'Accounts', () => nav.pushNamed(AppRoutes.accounts)),
                    _row(Icons.savings_outlined, 'Saving goals', () => nav.pushNamed(AppRoutes.savings)),
                    _row(Icons.notifications_outlined, 'Notifications',
                        () => nav.pushNamed(AppRoutes.notifications)),
                    ValueListenableBuilder<SyncStatus>(
                      valueListenable: context.read<SyncEngine>().status,
                      builder: (_, st, __) => _row(Icons.sync, 'Sync', () => nav.pushNamed(AppRoutes.syncStatus),
                          subtitle: syncSubtitle(st)),
                    ),
                  ]),
                  const SizedBox(height: 20),
                  Builder(builder: (context) {
                    final lock = context.watch<AppLockService>();
                    return SettingsGroup(title: 'Security', children: [
                      SettingsSwitch(
                        icon: Icons.fingerprint,
                        title: 'App lock',
                        subtitle: lock.supported
                            ? 'Ask for your fingerprint, face or phone PIN when you open Flowance'
                            : 'Set a screen lock on this phone to use app lock',
                        value: lock.enabled,
                        onChanged: lock.supported
                            ? (on) async {
                                final ok = await lock.setEnabled(on);
                                if (!ok && on && context.mounted) {
                                  _toast('App lock was not turned on. Confirm with your fingerprint, face or PIN to enable it.');
                                }
                              }
                            : null,
                      ),
                    ]);
                  }),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                    child: Text('You are signed in on this phone. Changing your password signs you out of every device.', style: theme.textTheme.bodySmall),
                  ),
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text('Appearance', style: theme.textTheme.titleSmall),
                  ),
                  FlowCard(
                    child: SizedBox(
                      width: double.infinity,
                      child: Builder(builder: (context) {
                        final current = const {'system', 'light', 'dark'}.contains(prefs.theme)
                            ? prefs.theme
                            : 'system';
                        return SegmentedButton<String>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: 'system', label: Text('System')),
                            ButtonSegment(value: 'light', label: Text('Light')),
                            ButtonSegment(value: 'dark', label: Text('Dark')),
                          ],
                          selected: {current},
                          onSelectionChanged: (s) => prefs.update({'theme': s.first}),
                        );
                      }),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _group('Data & privacy', [
                    _row(Icons.ios_share, 'Export my data', _export,
                        subtitle: _exporting ? 'Preparing your file…' : 'Share all transactions on this phone as a CSV file'),
                    _row(Icons.delete_outline, 'Delete account and data', _confirmDeleteAccount,
                        color: red, subtitle: 'Permanently erases your account from our servers'),
                  ]),
                  const SizedBox(height: 20),
                  _group('About', [
                    _row(
                      Icons.info_outline,
                      'About Flowance',
                      () => showAboutDialog(
                        context: context,
                        applicationName: 'Flowance',
                        applicationVersion: kAppVersion,
                        applicationLegalese:
                            'Personal finance that works offline and syncs when you are back online.',
                      ),
                    ),
                  ]),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _confirmLogout,
                      icon: const Icon(Icons.logout),
                      label: const Text('Sign out'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: red,
                        side: BorderSide(color: red, width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Center(child: Text('Flowance v$kAppVersion', style: theme.textTheme.bodySmall)),
                ],
              ),
            ),
    );
  }
}

class _DeleteAccountDialog extends StatefulWidget {
  final int unsynced;
  const _DeleteAccountDialog({this.unsynced = 0});

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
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
