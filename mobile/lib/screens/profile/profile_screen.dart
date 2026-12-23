import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/app_lock_service.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/preferences_service.dart';
import '../../core/services/sync_service.dart';
import '../../models/user_model.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/services/export_service.dart';
import '../../core/services/finance_api.dart';
import '../../widgets/settings_widgets.dart';
import '../../widgets/ui.dart';

// ponytail: mirrors pubspec.yaml `version`; add package_info_plus if this drifts.
const kAppVersion = '1.0.0';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _isLoading = false;
  String? _errorMessage;
  User? _user;

  @override
  void initState() {
    super.initState();
    _loadUserProfile();
  }

  Future<void> _loadUserProfile() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authService = Provider.of<AuthService>(context, listen: false);

      if (authService.token == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            Navigator.of(context).pushReplacementNamed(AppRoutes.login);
          }
        });
        return;
      }

      final user = await authService.getUserProfile() ?? authService.currentUser;
      if (!mounted) return;

      setState(() {
        _user = user;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load profile: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _logout() async {
    final syncService = Provider.of<SyncService>(context, listen: false);
    final preferences = Provider.of<PreferencesService>(context, listen: false);
    final authService = Provider.of<AuthService>(context, listen: false);

    setState(() => _isLoading = true);
    try {
      await syncService.clearLocalData();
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
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _DeleteAccountDialog(),
    );
  }

  void _confirmLogout() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Sign out?'),
          content: const Text('Sign out of Flowance on this device? Data not yet synced will be pushed first; your account and data stay safe on the server.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                _logout();
              },
              child: Text(
                'Sign out',
                style: TextStyle(color: AppTheme.money(context, income: false)),
              ),
            ),
          ],
        );
      },
    );
  }

  void _toast(String msg) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _editProfile() async {
    final auth = context.read<AuthService>();
    final u = auth.currentUser;
    if (u == null) return;
    final first = TextEditingController(text: u.firstName);
    final last = TextEditingController(text: u.lastName);
    final email = TextEditingController(text: u.email);
    final key = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Edit profile'),
        content: Form(
          key: key,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(controller: first, decoration: const InputDecoration(labelText: 'First name'), textCapitalization: TextCapitalization.words, maxLength: 100, validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your first name' : null),
              TextFormField(controller: last, decoration: const InputDecoration(labelText: 'Last name'), textCapitalization: TextCapitalization.words, maxLength: 100, validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your last name' : null),
              TextFormField(controller: email, decoration: const InputDecoration(labelText: 'Email'), keyboardType: TextInputType.emailAddress, validator: (v) => (v ?? '').contains('@') ? null : 'Enter a valid email'),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () { if (key.currentState!.validate()) Navigator.pop(c, true); }, child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final saved = await auth.updateProfile(firstName: first.text.trim(), lastName: last.text.trim(), email: email.text.trim().toLowerCase());
    if (!mounted) return;
    setState(() => _user = auth.currentUser);
    _toast(saved ? 'Profile updated' : 'Could not update your profile. That email may already be in use, or you are offline.');
  }

  Future<void> _changePassword() async {
    final auth = context.read<AuthService>();
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    final key = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Change password'),
        content: Form(
          key: key,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(controller: current, obscureText: true, decoration: const InputDecoration(labelText: 'Current password'), validator: (v) => (v ?? '').isEmpty ? 'Enter your current password' : null),
              TextFormField(controller: next, obscureText: true, decoration: const InputDecoration(labelText: 'New password'), validator: (v) => (v ?? '').length < 8 ? 'Use at least 8 characters' : ((v ?? '').length > 72 ? 'Use 72 characters or fewer' : null)),
              TextFormField(controller: confirm, obscureText: true, decoration: const InputDecoration(labelText: 'Repeat new password'), validator: (v) => v != next.text ? 'The passwords do not match' : null),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () { if (key.currentState!.validate()) Navigator.pop(c, true); }, child: const Text('Change')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final changed = await auth.updatePassword(currentPassword: current.text, newPassword: next.text);
    if (!mounted) return;
    if (!changed) {
      _toast('Could not change the password. Check your current password and your connection.');
      return;
    }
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
      final n = await exportTransactions(context.read<ExpenseRepository>(), context.read<FinanceApi>());
      if (mounted && n == 0) _toast('You have no transactions to export yet.');
    } catch (_) {
      if (mounted) _toast('Could not export your data. Try again.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _initials(User u) {
    final f = u.firstName.trim(), l = u.lastName.trim();
    final s = '${f.isEmpty ? '' : f[0]}${l.isEmpty ? '' : l[0]}'.toUpperCase();
    return s.isEmpty ? '?' : s;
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

    if (_errorMessage != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Could not load your profile. Check your connection and retry.',
                  textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 16),
              ElevatedButton(onPressed: _loadUserProfile, child: const Text('Retry')),
            ]),
          ),
        ),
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
                        decoration: const BoxDecoration(color: AppTheme.indigo, shape: BoxShape.circle),
                        child: Text(_initials(user),
                            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${user.firstName} ${user.lastName}'.trim(),
                              style: theme.textTheme.headlineSmall),
                          const SizedBox(height: 2),
                          Text(user.email, style: theme.textTheme.bodySmall),
                          if (user.createdAt != null) ...[
                            const SizedBox(height: 2),
                            Text('Member since ${prefs.formatDate(user.createdAt!)}',
                                style: theme.textTheme.bodySmall),
                          ],
                        ]),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 20),
                  _group('Account', [
                    _row(Icons.person_outline, 'Edit profile', _editProfile),
                    _row(Icons.lock_outline, 'Change password', _changePassword),
                    _row(Icons.tune, 'Preferences', () => nav.pushNamed(AppRoutes.preferences)),
                    _row(Icons.category_outlined, 'Categories & payment methods',
                        () => nav.pushNamed(AppRoutes.manageCatalog)),
                    _row(Icons.savings_outlined, 'Saving goals', () => nav.pushNamed(AppRoutes.savings)),
                    _row(Icons.notifications_outlined, 'Notifications',
                        () => nav.pushNamed(AppRoutes.notifications)),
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
                  _group('Your data', [
                    _row(Icons.ios_share, 'Export my data', _export,
                        subtitle: _exporting ? 'Preparing your file…' : 'Share all transactions as a CSV file'),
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
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: _confirmDeleteAccount,
                      style: TextButton.styleFrom(
                        foregroundColor: red,
                        minimumSize: const Size(44, 44),
                      ),
                      child: const Text('Delete account'),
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
  const _DeleteAccountDialog();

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
          const SizedBox(height: 16),
          TextField(
            controller: _typed,
            enabled: !_isDeleting,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Type DELETE to confirm'),
            onChanged: (_) => setState(() => _error = null),
          ),
          const SizedBox(height: 12),
          TextField(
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
