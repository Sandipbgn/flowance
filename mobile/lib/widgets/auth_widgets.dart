import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import '../core/constants/app_theme.dart';
import 'ui.dart';

/// Indigo band with the wordmark, then a rounded sheet that overlaps it.
/// The body scrolls and stays above the keyboard; the band does not resize.
class AuthShell extends StatelessWidget {
  final List<Widget> children;
  const AuthShell({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(children: [
            GradientHeader(
              padding: EdgeInsets.fromLTRB(24, MediaQuery.of(context).padding.top + 24, 24, 52),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Flowance',
                      style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                  SizedBox(height: 6),
                  Text('Know where every rupee went.', style: TextStyle(color: Colors.white70, fontSize: 15)),
                ],
              ),
            ),
            Transform.translate(
              offset: const Offset(0, -28),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class AuthErrorBanner extends StatelessWidget {
  final String message;
  const AuthErrorBanner(this.message, {super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(color: AppTheme.errorColor.withOpacity(0.1), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.error_outline, color: AppTheme.errorColor),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: const TextStyle(color: AppTheme.errorColor))),
        ]),
      );
}

/// Password field with a show/hide toggle.
class PasswordField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final String? helper;
  final TextInputAction action;
  final String? Function(String?)? validator;
  final VoidCallback? onSubmit;
  final List<String> autofill;
  final bool enabled;
  const PasswordField({
    super.key,
    required this.controller,
    this.label = 'Password',
    this.helper,
    this.action = TextInputAction.done,
    this.validator,
    this.onSubmit,
    this.autofill = const [AutofillHints.password],
    this.enabled = true,
  });

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hide = true;

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: widget.controller,
        obscureText: _hide,
        inputFormatters: [LengthLimitingTextInputFormatter(128)],
        enabled: widget.enabled,
        textInputAction: widget.action,
        autofillHints: widget.autofill,
        enableSuggestions: false,
        autocorrect: false,
        onFieldSubmitted: (_) => widget.onSubmit?.call(),
        validator: widget.validator,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: widget.helper,
          helperMaxLines: 2,
          prefixIcon: const Icon(Icons.lock_outline),
          suffixIcon: IconButton(
            tooltip: _hide ? 'Show password' : 'Hide password',
            icon: Icon(_hide ? Icons.visibility_off_outlined : Icons.visibility_outlined),
            onPressed: () => setState(() => _hide = !_hide),
          ),
        ),
      );
}
