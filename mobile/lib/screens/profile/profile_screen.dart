import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/preferences_service.dart';
import '../../core/services/sync_service.dart';
import '../../models/user_model.dart';
import '../sync/sync_screen.dart' show syncSubtitle;
import '../../widgets/settings_widgets.dart';
import '../../widgets/ui.dart';
import 'profile_logic.dart';

// ponytail: mirrors pubspec.yaml `version`; add package_info_plus if this drifts.
const kAppVersion = '1.0.0';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  User? _user;

  @override
  void initState() {
    super.initState();
    _user = context.read<AuthService>().currentUser;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadUserProfile();
    });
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

  Widget _row(IconData icon, String title, VoidCallback onTap, {Color? color, String? subtitle}) =>
      SettingsRow(icon: icon, title: title, subtitle: subtitle, onTap: onTap, color: color);

  Widget _group(String title, List<Widget> rows) => SettingsGroup(title: title, children: rows);

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final theme = Theme.of(context);
    final nav = Navigator.of(context);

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
                    key: const ValueKey('settings_profile_row'),
                    padding: const EdgeInsets.all(14),
                    onTap: () => nav.pushNamed(AppRoutes.me).then((_) {
                      if (mounted) setState(() => _user = context.read<AuthService>().currentUser);
                    }),
                    child: Row(children: [
                      Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: avatarColor(user.fullName), shape: BoxShape.circle),
                        child: Text(initialsOf(user.firstName, user.lastName),
                            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(user.fullName.trim(), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                          Text('View profile, security and data', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                        ]),
                      ),
                      Icon(Icons.chevron_right, color: AppTheme.sub(context)),
                    ]),
                  ),
                  const SizedBox(height: 20),
                  _group('App', [
                    _row(Icons.tune, 'Preferences', () => nav.pushNamed(AppRoutes.preferences)),
                    _row(Icons.category_outlined, 'Categories',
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
                  const SizedBox(height: 4),
                  Center(child: Text('Flowance v$kAppVersion', style: theme.textTheme.bodySmall)),
                ],
              ),
            ),
    );
  }
}
