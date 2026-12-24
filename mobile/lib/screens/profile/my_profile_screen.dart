import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/local/local_attachment_repository.dart';
import '../../core/repositories/account_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/repositories/income_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/app_lock_service.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/preferences_service.dart';
import '../../models/user_model.dart';
import '../../widgets/settings_widgets.dart';
import '../../widgets/ui.dart';
import 'account_actions.dart';
import 'profile_logic.dart';
import 'profile_sheets.dart';
import 'profile_stats.dart';

/// "Me": identity, local stats, personal details, money, security, data and sign out.
class MyProfileScreen extends StatefulWidget {
  const MyProfileScreen({super.key});
  @override
  State<MyProfileScreen> createState() => _MyProfileScreenState();
}

class _MyProfileScreenState extends State<MyProfileScreen> {
  User? _user;
  ProfileStats? _stats;
  bool _busy = false, _exporting = false;

  @override
  void initState() {
    super.initState();
    _user = context.read<AuthService>().currentUser;
    // After the first frame: getUserProfile notifies listeners, which is not allowed during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _refresh();
      _loadStats();
    });
  }

  /// Shows the stored profile at once; the background refresh falls back to it offline.
  Future<void> _refresh() async {
    try {
      final u = await context.read<AuthService>().getUserProfile();
      if (mounted && u != null) setState(() => _user = u);
    } catch (_) {}
  }

  Future<void> _loadStats() async {
    final s = await ProfileStats.load(context.read<ExpenseRepository>(), context.read<IncomeRepository>(), context.read<AccountRepository>(),
        context.read<LocalAttachmentRepository>());
    if (mounted) setState(() => _stats = s);
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _edit() async {
    if (await showEditProfileSheet(context) != true || !mounted) return;
    setState(() => _user = context.read<AuthService>().currentUser);
    _toast('Profile updated');
  }

  Future<void> _currency() async {
    final prefs = context.read<PreferencesService>();
    final code = await showCurrencySheet(context, prefs.currency);
    if (code == null || code == prefs.currency || !mounted) return;
    final ok = await prefs.update({'currency': code});
    if (mounted && !ok) _toast('Saved on this device. It will sync when you are back online.');
  }

  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    final msg = await exportMyData(context);
    if (!mounted) return;
    setState(() => _exporting = false);
    if (msg != null) _toast(msg);
  }

  @override
  Widget build(BuildContext context) {
    final user = _user;
    if (user == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Profile')),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('You are not logged in'),
            const SizedBox(height: 16),
            ElevatedButton(onPressed: () => Navigator.of(context).pushReplacementNamed(AppRoutes.login), child: const Text('Log in')),
          ]),
        ),
      );
    }
    if (_busy) return Scaffold(appBar: AppBar(title: const Text('Profile')), body: const Center(child: CircularProgressIndicator()));
    final prefs = context.watch<PreferencesService>();
    final lock = context.watch<AppLockService>();
    final red = AppTheme.money(context, income: false);
    final nav = Navigator.of(context);
    final phone = (user.phone ?? '').trim();
    return Scaffold(
      body: ListView(padding: EdgeInsets.zero, children: [
        _Hero(user: user, onEdit: _edit),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _StatsStrip(stats: _stats),
            const SizedBox(height: 20),
            SettingsGroup(title: 'Personal details', children: [
              SettingsRow(icon: Icons.person_outline, title: user.fullName.trim(), subtitle: 'Name · needs internet to change', onTap: _edit),
              SettingsRow(icon: Icons.mail_outline, title: user.email, subtitle: 'Email · used to sign in'),
              SettingsRow(icon: Icons.phone_outlined, title: phone.isEmpty ? 'Add a phone number' : phone, subtitle: 'Phone · optional', onTap: _edit),
            ]),
            const SizedBox(height: 20),
            SettingsGroup(title: 'Money', children: [
              SettingsRow(icon: Icons.payments_outlined, title: 'Display currency', subtitle: '${prefs.currencyInfo.code} · ${prefs.currencyInfo.symbol} · ${prefs.currencyInfo.name}', onTap: _currency),
              SettingsRow(icon: Icons.account_balance_wallet_outlined, title: 'Accounts', subtitle: 'Cash, bank and wallets', onTap: () => nav.pushNamed(AppRoutes.accounts).then((_) => _loadStats())),
            ]),
            const SizedBox(height: 20),
            SettingsGroup(title: 'Security', children: [
              SettingsRow(icon: Icons.lock_outline, title: 'Change password', subtitle: 'Needs internet. Signs you out everywhere.', onTap: () => changePasswordFlow(context)),
              SettingsSwitch(
                icon: Icons.fingerprint,
                title: 'App lock',
                subtitle: lock.supported ? 'Ask for your fingerprint, face or phone PIN when you open Flowance' : 'Set a screen lock on this phone to use app lock',
                value: lock.enabled,
                onChanged: lock.supported
                    ? (on) async {
                        final ok = await lock.setEnabled(on);
                        if (!ok && on && mounted) _toast('App lock was not turned on. Confirm with your fingerprint, face or PIN to enable it.');
                      }
                    : null,
              ),
              SettingsRow(icon: Icons.devices_outlined, title: 'Signed-in devices', subtitle: 'See and sign out your devices', onTap: () => nav.pushNamed(AppRoutes.devices)),
            ]),
            const SizedBox(height: 20),
            SettingsGroup(title: 'Data', children: [
              SettingsRow(icon: Icons.ios_share, title: 'Export my data', subtitle: _exporting ? 'Preparing your file…' : 'Share all transactions on this phone as a CSV file', onTap: _export),
              SettingsRow(icon: Icons.delete_outline, title: 'Delete account and data', subtitle: 'Permanently erases your account from our servers', color: red, onTap: () => showDeleteAccount(context)),
            ]),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => confirmSignOut(context, onBusy: (b) {
                  if (mounted) setState(() => _busy = b);
                }),
                icon: const Icon(Icons.logout),
                label: const Text('Sign out'),
                style: OutlinedButton.styleFrom(foregroundColor: red, side: BorderSide(color: red, width: 1.5)),
              ),
            ),
            SizedBox(height: 24 + MediaQuery.of(context).padding.bottom),
          ]),
        ),
      ]),
    );
  }
}

class _Hero extends StatelessWidget {
  final User user;
  final VoidCallback onEdit;
  const _Hero({required this.user, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    const white = TextStyle(color: Colors.white);
    return GradientHeader(
      padding: EdgeInsets.fromLTRB(8, MediaQuery.of(context).padding.top + 4, 8, 24),
      child: Column(children: [
        Align(
          alignment: Alignment.centerLeft,
          child: IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back, color: Colors.white), onPressed: () => Navigator.of(context).maybePop()),
        ),
        Semantics(
          label: 'Avatar for ${user.fullName.trim()}',
          excludeSemantics: true,
          child: Container(
            width: 96,
            height: 96,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: avatarColor(user.fullName), shape: BoxShape.circle, border: Border.all(color: Colors.white.withOpacity(0.85), width: 3)),
            child: Text(initialsOf(user.firstName, user.lastName), style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(children: [
            const SizedBox(height: 12),
            Text(user.fullName.trim(), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: white.copyWith(fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(user.email, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: white.copyWith(color: Colors.white70)),
            if (user.createdAt != null)
              Text('Member since ${DateFormat('MMMM yyyy').format(user.createdAt!.toLocal())}', textAlign: TextAlign.center, style: white.copyWith(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Edit profile'),
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white70), minimumSize: const Size(48, 48)),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _StatsStrip extends StatelessWidget {
  final ProfileStats? stats;
  const _StatsStrip({required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    String v(int? n) => s == null ? '…' : (n == null ? '—' : NumberFormat.decimalPattern().format(n));
    Widget tile(String key, String value, String label) => Expanded(
          child: Semantics(
            container: true,
            label: '$label: $value',
            excludeSemantics: true,
            child: Column(children: [
              FittedBox(fit: BoxFit.scaleDown, child: Text(value, key: ValueKey(key), style: AppTheme.amount(context, size: 24))),
              const SizedBox(height: 2),
              Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        );
    return FlowCard(
      key: const ValueKey('profile_stats'),
      child: Column(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          tile('stat_tx', v(s?.transactions), 'Transactions logged'),
          tile('stat_streak', v(s?.streak), 'Day streak'),
        ]),
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          tile('stat_acc', v(s?.accounts), 'Accounts'),
          tile('stat_bills', v(s?.bills), 'Bills attached'),
        ]),
      ]),
    );
  }
}
