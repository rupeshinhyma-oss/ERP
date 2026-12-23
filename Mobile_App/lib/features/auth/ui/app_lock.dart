import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../../core/providers.dart';
import '../../../core/storage/secure_store.dart';
import '../state/session_controller.dart';
import '../state/session_state.dart';

final biometricLockProvider = StateNotifierProvider<_BiometricPref, bool>((ref) => _BiometricPref(ref.read(secureStoreProvider)));

class _BiometricPref extends StateNotifier<bool> {
  _BiometricPref(this._store) : super(false) {
    _store.getFlag(StoreKeys.biometricLock).then((v) => state = v);
  }
  final SecureStore _store;

  Future<bool> set(bool enabled) async {
    if (enabled) {
      final auth = LocalAuthentication();
      final ok = await auth.isDeviceSupported() &&
          await auth.authenticate(localizedReason: 'Confirm to turn on fingerprint / face unlock');
      if (!ok) return false;
    }
    await _store.setFlag(StoreKeys.biometricLock, enabled);
    state = enabled;
    return true;
  }
}

/// Locks the app behind fingerprint / face / device PIN on cold start and after
/// 3 minutes in the background, when the user turned it on in Profile.
class AppLock extends ConsumerStatefulWidget {
  const AppLock({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<AppLock> createState() => _AppLockState();
}

class _AppLockState extends ConsumerState<AppLock> with WidgetsBindingObserver {
  bool _locked = true;
  bool _authenticating = false;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _pausedAt = DateTime.now();
    if (state == AppLifecycleState.resumed) {
      ref.read(sessionProvider.notifier).onResume();
      final away = _pausedAt == null ? Duration.zero : DateTime.now().difference(_pausedAt!);
      if (away > const Duration(minutes: 3)) setState(() => _locked = true);
    }
  }

  Future<void> _unlock() async {
    if (_authenticating) return;
    _authenticating = true;
    try {
      final ok = await LocalAuthentication().authenticate(localizedReason: 'Unlock the ERP app');
      if (ok && mounted) setState(() => _locked = false);
    } catch (_) {
      // no biometrics / cancelled: stay locked, user can retry
    } finally {
      _authenticating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = ref.watch(biometricLockProvider);
    final signedIn = ref.watch(sessionProvider.select((s) => s.status == SessionStatus.ready));
    if (!enabled || !signedIn || !_locked) return widget.child;
    WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
    return Stack(children: [
      widget.child,
      Positioned.fill(
        child: Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.fingerprint, size: 72),
              const SizedBox(height: 16),
              const Text('App locked'),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _unlock, icon: const Icon(Icons.lock_open), label: const Text('Unlock')),
            ]),
          ),
        ),
      ),
    ]);
  }
}
