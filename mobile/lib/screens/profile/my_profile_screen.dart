import 'package:flutter/material.dart';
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
import '../../core/services/sync_service.dart';
import '../../widgets/currency_change_sheet.dart';
import '../../widgets/settings_widgets.dart';
import '../../widgets/sync_chip.dart';
import '../sync/sync_screen.dart' show syncSubtitle;
import '../voice/voice_setting_row.dart';
import 'account_actions.dart';
import 'activity_log_screen.dart';
import 'profile_header.dart';
import 'profile_sheets.dart';
import 'profile_stats.dart';

// ponytail: mirrors pubspec.yaml `version`; add package_info_plus if this drifts.
const kAppVersion = '1.0.0';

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

  Future<void> _currency() => changeCurrencyFlow(context);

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
    final dark = AppTheme.isDark(context);
    final green = dark ? AppTheme.secondaryLightColor : AppTheme.secondaryColor;
    const amber = AppTheme.warningColor;
    const slate = Color(0xFF64708F);
    final sub = AppTheme.sub(context);
    Widget value(String v, {Widget? after}) => Row(mainAxisSize: MainAxisSize.min, children: [
          Text(v, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: sub)),
          if (after != null) ...[const SizedBox(width: 4), after] else Icon(Icons.chevron_right, color: sub),
        ]);
    final statsH = ProfileStatsTiles.heightFor(context);
    const gap = SizedBox(height: 20);
    return Scaffold(
      body: CustomScrollView(slivers: [
        ProfileHero(user: user, stats: _stats, onEdit: _edit),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            // The tiles reach up kStatsOverlap px into the hero; the sliver is that much shorter.
            child: SizedBox(
              height: statsH - kStatsOverlap,
              child: OverflowBox(
                alignment: Alignment.topCenter,
                minHeight: statsH,
                maxHeight: statsH,
                child: Transform.translate(offset: const Offset(0, -kStatsOverlap), child: ProfileStatsTiles(stats: _stats)),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.of(context).padding.bottom),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              SettingsGroup(title: 'Personal details', children: [
                SettingsRow(icon: Icons.person_outline, title: user.fullName.trim(), subtitle: 'Name · needs internet to change', onTap: _edit),
                SettingsRow(icon: Icons.mail_outline, title: user.email, subtitle: 'Email · used to sign in'),
                SettingsRow(icon: Icons.phone_outlined, title: phone.isEmpty ? 'Add a phone number' : phone, subtitle: 'Phone · optional', onTap: _edit),
              ]),
              gap,
              SettingsGroup(title: 'Money', children: [
                SettingsRow(
                    icon: Icons.payments_outlined,
                    color: green,
                    title: 'Display currency',
                    subtitle: '${prefs.currencyInfo.symbol} · ${prefs.currencyInfo.name}',
                    trailing: value(prefs.currencyInfo.code),
                    onTap: _currency),
                SettingsRow(
                    icon: Icons.account_balance_wallet_outlined,
                    color: green,
                    title: 'Accounts',
                    subtitle: 'Cash, bank and wallets',
                    trailing: value(_stats?.accounts?.toString() ?? ''),
                    onTap: () => nav.pushNamed(AppRoutes.accounts).then((_) => _loadStats())),
              ]),
              gap,
              SettingsGroup(title: 'App', children: [
                SettingsRow(icon: Icons.tune, title: 'Preferences', subtitle: 'Currency, reminders and alerts', onTap: () => nav.pushNamed(AppRoutes.preferences)),
                const VoiceSettingRow(),
                SettingsRow(icon: Icons.category_outlined, title: 'Categories', subtitle: 'Add, edit and reorder', onTap: () => nav.pushNamed(AppRoutes.manageCatalog)),
                SettingsRow(icon: Icons.notifications_outlined, title: 'Notifications', onTap: () => nav.pushNamed(AppRoutes.notifications)),
                _syncRow(nav),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Appearance', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'system', label: Text('System')),
                          ButtonSegment(value: 'light', label: Text('Light')),
                          ButtonSegment(value: 'dark', label: Text('Dark')),
                        ],
                        selected: {const {'system', 'light', 'dark'}.contains(prefs.theme) ? prefs.theme : 'system'},
                        onSelectionChanged: (s) => prefs.update({'theme': s.first}),
                      ),
                    ),
                  ]),
                ),
                SettingsRow(
                  icon: Icons.info_outline,
                  title: 'About Flowance',
                  subtitle: 'Version $kAppVersion',
                  onTap: () => showAboutDialog(
                    context: context,
                    applicationName: 'Flowance',
                    applicationVersion: kAppVersion,
                    applicationLegalese: 'Personal finance that works offline and syncs when you are back online.',
                  ),
                ),
              ]),
              gap,
              SettingsGroup(title: 'Security', children: [
                SettingsRow(icon: Icons.lock_outline, color: amber, title: 'Change password', subtitle: 'Needs internet. Signs you out everywhere.', onTap: () => changePasswordFlow(context)),
                SettingsRow(
                  icon: Icons.fingerprint,
                  color: amber,
                  title: 'App lock',
                  subtitle: lock.supported ? 'Ask for your fingerprint, face or phone PIN when you open Flowance' : 'Set a screen lock on this phone to use app lock',
                  onTap: lock.supported ? () => _setLock(lock, !lock.enabled) : null,
                  trailing: value(lock.enabled ? 'On' : 'Off', after: Switch(value: lock.enabled, onChanged: lock.supported ? (on) => _setLock(lock, on) : null)),
                ),
                SettingsRow(icon: Icons.devices_outlined, color: amber, title: 'Signed-in devices', subtitle: 'See and sign out your devices', onTap: () => nav.pushNamed(AppRoutes.devices)),
              ]),
              gap,
              SettingsGroup(title: 'Data', children: [
                SettingsRow(icon: Icons.ios_share, color: slate, title: 'Export my data', subtitle: _exporting ? 'Preparing your file…' : 'Share all transactions on this phone as a CSV file', onTap: _export),
                SettingsRow(
                    icon: Icons.history,
                    color: slate,
                    title: 'Activity log',
                    subtitle: 'See recent changes and undo them',
                    onTap: () => nav.push(MaterialPageRoute(builder: (_) => const ActivityLogScreen()))),
                const SizedBox(height: 8),
                SettingsRow(icon: Icons.delete_outline, title: 'Delete account and data', subtitle: 'Permanently erases your account from our servers', color: red, onTap: () => showDeleteAccount(context)),
              ]),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () => confirmSignOut(context, onBusy: (b) {
                  if (mounted) setState(() => _busy = b);
                }),
                icon: const Icon(Icons.logout, size: 20),
                label: const Text('Sign out'),
                style: TextButton.styleFrom(foregroundColor: red, minimumSize: const Size.fromHeight(52), textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _syncRow(NavigatorState nav) {
    final engine = engineOf(context);
    Widget row(SyncStatus? st) => SettingsRow(
        icon: Icons.sync, title: 'Sync', subtitle: st == null ? null : syncSubtitle(st), onTap: () => nav.pushNamed(AppRoutes.syncStatus));
    return engine == null
        ? row(null)
        : ValueListenableBuilder<SyncStatus>(valueListenable: engine.status, builder: (_, st, __) => row(st));
  }

  Future<void> _setLock(AppLockService lock, bool on) async {
    final ok = await lock.setEnabled(on);
    if (!ok && on && mounted) _toast('App lock was not turned on. Confirm with your fingerprint, face or PIN to enable it.');
  }
}
