import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/auth_service.dart';
import '../../widgets/auth_widgets.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _login() async {
    if (_busy || _formKey.currentState?.validate() != true) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await context.read<AuthService>().login(email: _email.text.trim(), password: _password.text);
    if (!mounted) return;
    if (result?['success'] == true) {
      Navigator.of(context).pushReplacementNamed(AppRoutes.home);
      return;
    }
    setState(() {
      _busy = false;
      _error = '${result?['error'] ?? 'Could not log in. Check your details and try again.'}';
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AuthShell(children: [
      AutofillGroup(
        child: Form(
          key: _formKey,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Welcome back', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 16),
            if (_error != null) AuthErrorBanner(_error!),
            TextFormField(inputFormatters: [LengthLimitingTextInputFormatter(254)],
              controller: _email,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              autovalidateMode: AutovalidateMode.onUserInteraction,
              decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.email_outlined)),
              validator: (v) {
                final s = (v ?? '').trim();
                if (s.isEmpty) return 'Enter your email';
                if (!s.contains('@') || !s.contains('.')) return 'Enter a valid email, like you@example.com';
                return null;
              },
            ),
            const SizedBox(height: 16),
            PasswordField(
              controller: _password,
              enabled: !_busy,
              onSubmit: _login,
              validator: (v) => (v ?? '').isEmpty ? 'Enter your password' : null,
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _busy ? null : _login,
              child: _busy
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                  : const Text('Log in'),
            ),
            const SizedBox(height: 8),
            Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('New to Flowance?', style: TextStyle(color: AppTheme.sub(context))),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                onPressed: _busy ? null : () => Navigator.of(context).pushReplacementNamed(AppRoutes.register),
                child: const Text('Create an account'),
              ),
            ]),
          ]),
        ),
      ),
    ]);
  }
}
