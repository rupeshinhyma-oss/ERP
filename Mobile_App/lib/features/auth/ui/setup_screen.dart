import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../state/session_controller.dart';

/// Shown only when the app was built without `ERP_MAIN_API_URL`.
/// Explains the `--dart-define-from-file` build command and lets developers
/// connect by entering the ERP_Main URL on the device.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});
  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  final _form = GlobalKey<FormState>();
  final _url = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).configureServerUrl(_url.text);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.settings_suggest_outlined, size: 56, color: AppColors.slate400),
                    const SizedBox(height: 12),
                    Text('App not configured', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 8),
                    const Text(
                      'This build has no ERP_Main address.\nBuild with:\nflutter run --dart-define-from-file=env/production.json',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.slate500),
                    ),
                    const SizedBox(height: 24),
                    if (_error != null) ...[
                      ErrorBanner(_error!, onClose: () => setState(() => _error = null)),
                      const SizedBox(height: 14),
                    ],
                    TextFormField(
                      controller: _url,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.done,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'ERP_Main API URL',
                        hintText: 'https://erp-main.onrender.com or http://192.168.1.10:8000',
                        prefixIcon: Icon(Icons.link),
                      ),
                      validator: (v) {
                        final text = (v ?? '').trim();
                        if (text.isEmpty) return 'Enter your ERP_Main server URL';
                        if (!AppConfig.isValidApiBase(text)) return 'Enter a valid http:// or https:// URL';
                        return null;
                      },
                      onFieldSubmitted: (_) => _connect(),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _saving ? null : _connect,
                      child: _saving
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                          : const Text('Connect'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
