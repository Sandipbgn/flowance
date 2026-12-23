import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/auth_service.dart';
import '../../widgets/auth_widgets.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _consent = false;
  bool _consentMissing = false;
  String? _error;
  String? _emailTaken; // shown inline under the email field

  Future<void> _register() async {
    if (_busy) return;
    _emailTaken = null;
    final valid = _formKey.currentState?.validate() == true;
    if (!_consent) setState(() => _consentMissing = true);
    if (!valid || !_consent) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await context.read<AuthService>().register(
          firstName: _first.text.trim(),
          lastName: _last.text.trim(),
          email: _email.text.trim(),
          password: _password.text,
          dataPrivacyConsent: _consent,
        );
    if (!mounted) return;
    if (result?['success'] == true) {
      Navigator.of(context).pushReplacementNamed(AppRoutes.home);
      return;
    }
    final msg = '${result?['error'] ?? 'Could not create your account. Try again.'}';
    setState(() {
      _busy = false;
      if (result?['statusCode'] == 409) {
        _emailTaken = 'This email already has an account. Log in instead.';
      } else {
        _error = msg;
      }
    });
    if (_emailTaken != null) _formKey.currentState?.validate();
  }

  @override
  void dispose() {
    for (final c in [_first, _last, _email, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _required(String? v, String what) => (v ?? '').trim().isEmpty ? 'Enter your $what' : null;

  @override
  Widget build(BuildContext context) {
    const next = TextInputAction.next;
    InputDecoration deco(String label, IconData icon) => InputDecoration(labelText: label, prefixIcon: Icon(icon));
    const auto = AutovalidateMode.onUserInteraction;
    return AuthShell(children: [
      AutofillGroup(
        child: Form(
          key: _formKey,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Create your account', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 16),
            if (_error != null) AuthErrorBanner(_error!),
            TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(50)],
              controller: _first,
              enabled: !_busy,
              textInputAction: next,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.givenName],
              autovalidateMode: auto,
              maxLength: 100,
              decoration: deco('First name', Icons.person_outline).copyWith(counterText: ''),
              validator: (v) => _required(v, 'first name'),
            ),
            const SizedBox(height: 16),
            TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(50)],
              controller: _last,
              enabled: !_busy,
              textInputAction: next,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.familyName],
              autovalidateMode: auto,
              maxLength: 100,
              decoration: deco('Last name', Icons.person_outline).copyWith(counterText: ''),
              validator: (v) => _required(v, 'last name'),
            ),
            const SizedBox(height: 16),
            TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(254)],
              controller: _email,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              textInputAction: next,
              autofillHints: const [AutofillHints.email],
              autovalidateMode: auto,
              decoration: deco('Email', Icons.email_outlined),
              onChanged: (_) => _emailTaken = null,
              validator: (v) {
                final s = (v ?? '').trim();
                if (s.isEmpty) return 'Enter your email';
                if (!s.contains('@') || !s.contains('.')) return 'Enter a valid email, like you@example.com';
                return _emailTaken;
              },
            ),
            const SizedBox(height: 16),
            PasswordField(
              controller: _password,
              enabled: !_busy,
              action: next,
              autofill: const [AutofillHints.newPassword],
              helper: 'At least 8 characters. A short phrase works well.',
              validator: (v) {
                final s = v ?? '';
                if (s.isEmpty) return 'Choose a password';
                if (s.length < 8) return 'Use at least 8 characters (${s.length} so far)';
                if (s.length > 72) return 'Use 72 characters or fewer';
                return null;
              },
            ),
            const SizedBox(height: 16),
            PasswordField(
              controller: _confirm,
              enabled: !_busy,
              label: 'Confirm password',
              autofill: const [AutofillHints.newPassword],
              onSubmit: _register,
              validator: (v) => (v ?? '').isEmpty
                  ? 'Repeat your password'
                  : (v != _password.text ? 'The passwords do not match' : null),
            ),
            const SizedBox(height: 8),
            // The server requires explicit consent (dataPrivacyConsent), so this line is real.
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: _busy ? null : () => setState(() => _consent = !_consent),
              child: Row(children: [
                Checkbox(
                  value: _consent,
                  onChanged: _busy ? null : (v) => setState(() => _consent = v ?? false),
                ),
                const Expanded(child: Text('I agree to Flowance storing my data to run my account.')),
              ]),
            ),
            if (_consentMissing && !_consent)
              const Padding(
                padding: EdgeInsets.only(left: 12, bottom: 4),
                child: Text('Tick the box to continue.', style: TextStyle(color: AppTheme.errorColor, fontSize: 12)),
              ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _busy ? null : _register,
              child: _busy
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                  : const Text('Create account'),
            ),
            const SizedBox(height: 8),
            Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('Already have an account?', style: TextStyle(color: AppTheme.sub(context))),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                onPressed: _busy ? null : () => Navigator.of(context).pushReplacementNamed(AppRoutes.login),
                child: const Text('Log in'),
              ),
            ]),
          ]),
        ),
      ),
    ]);
  }
}
