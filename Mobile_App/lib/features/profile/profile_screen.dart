import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';

import '../../core/network/api_exception.dart';
import '../../core/network/offline.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../auth/state/session_controller.dart';
import '../auth/ui/app_lock.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});
  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  List<Map<String, dynamic>>? _devices;
  String? _devicesError;

  @override
  void initState() {
    super.initState();
    _loadDevices();
  }

  Future<void> _loadDevices() async {
    final ctx = ref.read(sessionProvider).active;
    if (ctx == null || ctx.target.isControlPlane) return;
    try {
      final data = await ctx.api.get('/mobile/devices');
      if (mounted) setState(() => _devices = (data as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
    } on ApiException catch (e) {
      if (mounted) setState(() => _devicesError = e.isNotFound ? null : e.message);
    }
  }

  Future<void> _signOutDevice(Map<String, dynamic> d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Sign out this phone?'),
        content: Text('${d['device_name'] ?? 'Device'} will be signed out of ${ref.read(sessionProvider).active?.target.name}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(sessionProvider).active!.api.delete('/mobile/devices/${d['id']}');
      if (d['is_current'] == true) {
        await ref.read(sessionProvider.notifier).logout();
        return;
      }
      await _loadDevices();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  /// Optional, whenever the user wants (nothing forces it): POST /auth/change-password on the active ERP,
  /// or /global/user-auth/change-password on ERP_Main.
  Future<void> _changePassword() async {
    final ctx = ref.read(sessionProvider).active;
    if (ctx == null) return;
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: Text('Change password · ${ctx.target.name}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(error!, style: const TextStyle(color: AppColors.danger))),
              TextField(controller: current, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
              const SizedBox(height: 10),
              TextField(controller: next, obscureText: true, decoration: const InputDecoration(labelText: 'New password')),
              const SizedBox(height: 10),
              TextField(controller: confirm, obscureText: true, decoration: const InputDecoration(labelText: 'Confirm new password')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (current.text.isEmpty || next.text.isEmpty) return setD(() => error = 'Fill in both passwords.');
                if (next.text != confirm.text) return setD(() => error = 'The new passwords do not match.');
                Navigator.pop(d, true);
              },
              child: const Text('Change'),
            ),
          ],
        ),
      ),
    );
    final body = {'current_password': current.text, 'new_password': next.text};
    for (final c in [current, next, confirm]) {
      c.dispose();
    }
    if (ok != true) return;
    try {
      await ctx.api.post(ctx.target.isControlPlane ? '/global/user-auth/change-password' : '/auth/change-password', body: body);
      if (mounted) showSnack(context, 'Password changed.');
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final ctx = s.active;
    final p = ctx?.profile;
    final lock = ref.watch(biometricLockProvider);
    final device = ref.read(deviceIdentityProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              CircleAvatar(radius: 28, child: Text(p?.initials ?? 'U')),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p?.bestName ?? '', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                  if ((p?.email ?? '').isNotEmpty) Text(p!.email, style: const TextStyle(color: AppColors.slate500)),
                  if ((p?.phone ?? '').isNotEmpty) Text(p!.phone!, style: const TextStyle(color: AppColors.slate500)),
                  if ((p?.employeeCode ?? '').isNotEmpty) Text('Employee code: ${p!.employeeCode}', style: const TextStyle(color: AppColors.slate500)),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(children: [
            ListTile(title: const Text('Current ERP'), trailing: Text(ctx?.target.name ?? '')),
            ListTile(title: const Text('Role'), trailing: Text(ctx?.isSuperAdmin == true ? 'Admin' : (p?.roles.isNotEmpty == true ? p!.roles.join(', ') : 'User'))),
            SwitchListTile(
              title: const Text('Unlock with fingerprint / face'),
              value: lock,
              onChanged: (v) async {
                final ok = await ref.read(biometricLockProvider.notifier).set(v);
                if (!ok && context.mounted) showSnack(context, 'Biometric unlock is not available on this phone.', error: true);
              },
            ),
            if (ctx != null && (!ctx.target.isControlPlane || ctx.handler.auth.principalType != 'platform_admin'))
              ListTile(
                leading: const Icon(Icons.password),
                title: const Text('Change password'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _changePassword(),
              ),
            ListTile(
              leading: const Icon(Icons.cloud_sync_outlined),
              title: const Text('Offline changes'),
              subtitle: Text('${OfflineStore.instance.pendingCount} waiting · ${OfflineStore.instance.failedCount} rejected'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/offline'),
            ),
            ListTile(title: const Text('App version'), trailing: Text('${device.appVersion} (${device.buildNumber})')),
          ]),
        ),
        if (ctx != null && !ctx.target.isControlPlane) ...[
          const Padding(padding: EdgeInsets.fromLTRB(4, 20, 4, 8), child: Text('Signed-in phones', style: TextStyle(fontWeight: FontWeight.w600))),
          if (_devicesError != null) ErrorBanner(_devicesError!),
          if (_devices == null && _devicesError == null) const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator())),
          for (final d in _devices ?? const <Map<String, dynamic>>[])
            Card(
              child: ListTile(
                leading: Icon(d['platform'] == 'ios' ? Icons.phone_iphone : Icons.phone_android),
                title: Text('${d['device_name'] ?? 'Device'}${d['is_current'] == true ? '  (this phone)' : ''}'),
                subtitle: Text(d['revoked_at'] != null ? 'Signed out' : 'App ${d['app_version'] ?? '-'}'),
                trailing: d['revoked_at'] != null ? null : TextButton(onPressed: () => _signOutDevice(d), child: const Text('Sign out')),
              ),
            ),
        ],
        const SizedBox(height: 24),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
          icon: const Icon(Icons.logout),
          label: const Text('Sign out of all ERPs'),
          onPressed: s.busy
              ? null
              : () async {
                  final pending = OfflineStore.instance.pendingCount + OfflineStore.instance.failedCount;
                  if (pending > 0) {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (d) => AlertDialog(
                        title: const Text('Unsent changes'),
                        content: Text('$pending change${pending == 1 ? '' : 's'} made offline have not reached the server and will be lost if you sign out now.'),
                        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Stay signed in')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Sign out anyway'))],
                      ),
                    );
                    if (ok != true) return;
                  }
                  await ref.read(sessionProvider.notifier).logout();
                },
        ),
      ]),
    );
  }
}
