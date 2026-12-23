import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../state/session_controller.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _identifier = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _remember = true;
  bool _showPassword = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    ref.read(sessionProvider.notifier).savedLogin().then((saved) {
      if (!mounted) return;
      setState(() {
        _identifier.text = saved.identifier;
        _password.text = saved.password;
        _remember = saved.remember;
      });
    });
  }

  @override
  void dispose() {
    _identifier.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() => _error = null);
    try {
      await ref.read(sessionProvider.notifier).login(_identifier.text, _password.text, remember: _remember);
      TextInput.finishAutofillContext();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// POST /auth/forgot-password on each ERP: administrators are notified and reset it from Users.
  Future<void> _forgot() async {
    final id = TextEditingController(text: _identifier.text.trim());
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Forgot password'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Your administrator will be notified and will set a new password for you.'),
          const SizedBox(height: 12),
          TextField(controller: id, decoration: const InputDecoration(labelText: 'Email, username or phone')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, id.text.trim().isNotEmpty), child: const Text('Send request')),
        ],
      ),
    );
    final identifier = id.text.trim();
    id.dispose();
    if (ok != true) return;
    await ref.read(sessionProvider.notifier).requestPasswordReset(identifier);
    if (mounted) showSnack(context, 'Request sent. Your administrator has been notified.');
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final notice = session.notice;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Center(
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(16)),
                        child: const Icon(Icons.hub_outlined, color: Colors.white, size: 34),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text('INHYMA SOLUTIONS LLP', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    const Text('Sign in to your ERP', textAlign: TextAlign.center, style: TextStyle(color: AppColors.slate500)),
                    const SizedBox(height: 28),
                    if (_error != null || notice != null) ...[
                      ErrorBanner(_error ?? notice!, onClose: () {
                        setState(() => _error = null);
                        ref.read(sessionProvider.notifier).clearNotice();
                      }),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      controller: _identifier,
                      autofillHints: const [AutofillHints.username, AutofillHints.email],
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: const InputDecoration(labelText: 'Email, username or phone', prefixIcon: Icon(Icons.person_outline)),
                      validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your email, username or phone' : null,
                      onFieldSubmitted: (_) => _passwordFocus.requestFocus(),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _password,
                      focusNode: _passwordFocus,
                      obscureText: !_showPassword,
                      autofillHints: const [AutofillHints.password],
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                          onPressed: () => setState(() => _showPassword = !_showPassword),
                        ),
                      ),
                      validator: (v) => (v ?? '').isEmpty ? 'Enter your password' : null,
                      onFieldSubmitted: (_) => _submit(),
                    ),
                    const SizedBox(height: 6),
                    CheckboxListTile(
                      value: _remember,
                      onChanged: (v) => setState(() => _remember = v ?? true),
                      title: const Text('Remember me on this phone'),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(onPressed: session.busy ? null : _forgot, child: const Text('Forgot password?')),
                    ),
                    FilledButton(
                      onPressed: session.busy ? null : _submit,
                      child: session.busy
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                          : const Text('Sign in'),
                    ),
                    if (!AppConfig.hasBuildTimeConfig && AppConfig.erpMainApiBase.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: session.busy ? null : () => ref.read(sessionProvider.notifier).clearServerUrl(),
                        child: Text(
                          'Server: ${AppConfig.erpMainApiBase} · Change',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 12, color: AppColors.slate500),
                        ),
                      ),
                    ],
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
