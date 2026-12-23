import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/services/auth_service.dart';
import 'profile_logic.dart';

/// Shell for a form sheet: close button, discard confirm when [dirty], back button handled.
class _FormSheet extends StatelessWidget {
  final String title;
  final bool dirty;
  final List<Widget> children;
  const _FormSheet({required this.title, required this.dirty, required this.children});

  Future<void> _close(BuildContext context) async {
    if (!dirty) return Navigator.pop(context);
    final discard = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your edits have not been saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
        ],
      ),
    );
    if (discard == true && context.mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !dirty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _close(context);
        },
        child: SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
                IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: () => _close(context)),
              ]),
              ...children,
            ]),
          ),
        ),
      );
}

Future<bool?> _show(BuildContext context, Widget sheet) => showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false, // dragging would skip the discard confirmation
      isDismissible: false,
      builder: (_) => sheet,
    );

Future<bool?> showEditProfileSheet(BuildContext context) => _show(context, const _EditProfile());
Future<bool?> showChangePasswordSheet(BuildContext context) => _show(context, const _ChangePassword());

class _EditProfile extends StatefulWidget {
  const _EditProfile();
  @override
  State<_EditProfile> createState() => _EditProfileState();
}

class _EditProfileState extends State<_EditProfile> {
  final _key = GlobalKey<FormState>();
  late final String _f, _l, _p;
  late final TextEditingController _first, _last, _phone;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final u = context.read<AuthService>().currentUser;
    _f = u?.firstName ?? '';
    _l = u?.lastName ?? '';
    _p = u?.phone ?? '';
    _first = TextEditingController(text: _f);
    _last = TextEditingController(text: _l);
    _phone = TextEditingController(text: _p);
  }

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _phone.dispose();
    super.dispose();
  }

  bool get _dirty => _first.text.trim() != _f || _last.text.trim() != _l || _phone.text.trim() != _p;

  Future<void> _save() async {
    if (_busy || !_key.currentState!.validate()) return;
    if (!_dirty) return Navigator.pop(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = context.read<AuthService>();
    final ok = await auth.updateProfile(firstName: _first.text.trim(), lastName: _last.text.trim(), phone: _phone.text.trim());
    if (!mounted) return;
    if (ok) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = auth.lastError ?? 'Could not save your profile. You are offline or the server is unreachable; try again when you are connected.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final email = context.read<AuthService>().currentUser?.email ?? '';
    return _FormSheet(title: 'Edit profile', dirty: _dirty && !_busy, children: [
      Form(
        key: _key,
        onChanged: () => setState(() {}),
        child: Column(children: [
          Align(alignment: Alignment.centerLeft, child: Text('Saving your profile needs an internet connection.', style: Theme.of(context).textTheme.bodySmall)),
          const SizedBox(height: 8),
          TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(50)], controller: _first, enabled: !_busy, decoration: const InputDecoration(labelText: 'First name'), textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.next, maxLength: 100, validator: (v) => validateName(v, 'first name')),
          TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(50)], controller: _last, enabled: !_busy, decoration: const InputDecoration(labelText: 'Last name'), textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.next, maxLength: 100, validator: (v) => validateName(v, 'last name')),
          const SizedBox(height: 8),
          TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(20)], controller: _phone, enabled: !_busy, decoration: const InputDecoration(labelText: 'Phone (optional)', hintText: '+977 98XXXXXXXX'), keyboardType: TextInputType.phone, maxLength: 20, validator: validatePhone),
          const SizedBox(height: 8),
          TextFormField(initialValue: email, enabled: false, decoration: const InputDecoration(labelText: 'Email', helperText: 'Your email is how you sign in, so it cannot be changed here.', helperMaxLines: 2)),
        ]),
      ),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: AppTheme.money(context, income: false)))),
      const SizedBox(height: 16),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: _busy ? null : _save,
          child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save changes'),
        ),
      ),
    ]);
  }
}

class _ChangePassword extends StatefulWidget {
  const _ChangePassword();
  @override
  State<_ChangePassword> createState() => _ChangePasswordState();
}

class _ChangePasswordState extends State<_ChangePassword> {
  final _key = GlobalKey<FormState>();
  final _current = TextEditingController(), _next = TextEditingController(), _confirm = TextEditingController();
  bool _busy = false, _show = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_key.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = context.read<AuthService>();
    final ok = await auth.updatePassword(currentPassword: _current.text, newPassword: _next.text);
    if (!mounted) return;
    if (ok) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = auth.lastError ?? 'Could not change your password. Check your connection and try again.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = passwordStrength(_next.text);
    final colors = [AppTheme.sub(context), AppTheme.money(context, income: false), AppTheme.warningColor, AppTheme.money(context, income: true)];
    final toggle = IconButton(tooltip: _show ? 'Hide passwords' : 'Show passwords', icon: Icon(_show ? Icons.visibility_off : Icons.visibility), onPressed: () => setState(() => _show = !_show));
    return _FormSheet(
      title: 'Change password',
      dirty: (_current.text.isNotEmpty || _next.text.isNotEmpty || _confirm.text.isNotEmpty) && !_busy,
      children: [
        Form(
          key: _key,
          onChanged: () => setState(() {}),
          child: Column(children: [
            const SizedBox(height: 8),
            TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(128)], controller: _current, enabled: !_busy, obscureText: !_show, autofillHints: const [AutofillHints.password], textInputAction: TextInputAction.next, decoration: InputDecoration(labelText: 'Current password', suffixIcon: toggle), validator: (v) => (v ?? '').isEmpty ? 'Enter your current password' : null),
            const SizedBox(height: 12),
            TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(128)], controller: _next, enabled: !_busy, obscureText: !_show, autofillHints: const [AutofillHints.newPassword], textInputAction: TextInputAction.next, decoration: const InputDecoration(labelText: 'New password'), validator: (v) => (v ?? '').length < 8 ? 'Use at least 8 characters' : ((v ?? '').length > 72 ? 'Use 72 characters or fewer' : (v == _current.text ? 'Choose a password you have not used here' : null))),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                for (var i = 1; i <= 3; i++) Expanded(child: Container(height: 4, margin: const EdgeInsets.only(right: 4), decoration: BoxDecoration(color: _next.text.isNotEmpty && s >= i ? colors[s] : AppTheme.track(context), borderRadius: BorderRadius.circular(2)))),
              ]),
            ),
            Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(top: 4), child: Text(strengthLabels[s], style: Theme.of(context).textTheme.bodySmall))),
            const SizedBox(height: 12),
            TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(128)], controller: _confirm, enabled: !_busy, obscureText: !_show, textInputAction: TextInputAction.done, decoration: const InputDecoration(labelText: 'Repeat new password'), validator: (v) => v != _next.text ? 'The passwords do not match' : null, onFieldSubmitted: (_) => _save()),
          ]),
        ),
        const SizedBox(height: 12),
        Text('Changing your password needs an internet connection.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.devices_outlined, size: 18, color: AppTheme.sub(context)),
          const SizedBox(width: 8),
          Expanded(child: Text('Changing your password signs you out everywhere, including this phone. You will sign in again with the new one.', style: Theme.of(context).textTheme.bodySmall)),
        ]),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: AppTheme.money(context, income: false)))),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _busy ? null : _save,
            child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Change password and sign out'),
          ),
        ),
      ],
    );
  }
}
