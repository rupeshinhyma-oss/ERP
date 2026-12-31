import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:local_auth/local_auth.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';
import 'forms/hrms_forms.dart';

/// Inhyma › HRMS › Attendance — supports:
/// 1) Physical biometric machine / door access (ingested server-side)
/// 2) Mobile fingerprint testing punch (when policy `allow_mobile_biometric_punch` is enabled)
/// 3) Assigned office geofence GPS fallback (server enforces 100 m accuracy + radius)
/// 4) Full daily IN / OUT punch timeline & paired inside/outside durations.
class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  Map<String, dynamic>? _today;
  List<Map<String, dynamic>> _days = const [];
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  bool _loading = true;
  bool _punching = false;
  bool _bioPunching = false;
  String? _error;
  String? _gpsNote;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _today == null;
      _error = null;
    });
    try {
      final api = widget.ctx.api;
      final results = await Future.wait([
        api.get('/hrms/attendance/today'),
        api.get('/hrms/attendance/calendar', query: {'year': _month.year, 'month': _month.month}),
      ]);
      if (!mounted) return;
      setState(() {
        _today = results[0] is Map ? Map<String, dynamic>.from(results[0] as Map) : null;
        _days = (results[1] is List ? results[1] as List : const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
            .reversed
            .toList();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<Position?> _position() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      setState(() => _gpsNote = 'Turn on Location (GPS) to punch.');
      await Geolocator.openLocationSettings();
      return null;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      setState(() => _gpsNote = 'Location permission is needed to punch attendance.');
      if (perm == LocationPermission.deniedForever) await Geolocator.openAppSettings();
      return null;
    }
    setState(() => _gpsNote = 'Getting an accurate location…');
    // Take the best of a few fixes: the server rejects accuracy worse than 100 m.
    Position? best;
    for (var i = 0; i < 3; i++) {
      try {
        final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 15)),
        );
        if (best == null || p.accuracy < best.accuracy) best = p;
        if (best.accuracy <= 30) break;
      } catch (_) {}
    }
    if (best == null) {
      setState(() => _gpsNote = 'Could not get your location. Move to an open area and try again.');
      return null;
    }
    if (best.accuracy > 100) {
      setState(() => _gpsNote = 'Location accuracy is ${best!.accuracy.round()} m (needs 100 m or better). Move near a window or outside and try again.');
      return null;
    }
    setState(() => _gpsNote = null);
    return best;
  }

  /// Best-effort audit-only GPS capture for mobile fingerprint testing punches (never blocks).
  Future<Position?> _optionalAuditPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return null;
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 6)),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _punch(bool punchIn) async {
    setState(() => _punching = true);
    try {
      final p = await _position();
      if (p == null) return;
      await widget.ctx.api.post(punchIn ? '/hrms/attendance/punch-in' : '/hrms/attendance/punch-out', body: {
        'latitude': p.latitude,
        'longitude': p.longitude,
        'accuracy': p.accuracy.clamp(0, 100),
        'gps_timestamp': p.timestamp.toUtc().toIso8601String(),
      });
      if (mounted) showSnack(context, punchIn ? 'Punched in (office geofence).' : 'Punched out (office geofence).');
      await _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _punching = false);
    }
  }

  Future<void> _biometricPunch(String direction) async {
    setState(() => _bioPunching = true);
    try {
      final localAuth = LocalAuthentication();
      final supported = await localAuth.canCheckBiometrics || await localAuth.isDeviceSupported();
      if (!supported) {
        if (mounted) showSnack(context, 'Biometric authentication is not available on this device.', error: true);
        return;
      }
      final ok = await localAuth.authenticate(
        localizedReason: direction == 'IN'
            ? 'Verify fingerprint / face to punch IN (Test Mode)'
            : 'Verify fingerprint / face to punch OUT (Test Mode)',
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true),
      );
      if (!ok) {
        if (mounted) showSnack(context, 'Biometric verification cancelled.', error: true);
        return;
      }
      final pos = await _optionalAuditPosition();
      final body = <String, dynamic>{
        'direction': direction,
        'verification_method': 'FINGERPRINT',
        'device_label': 'mobile-app-test',
        if (pos != null) 'latitude': pos.latitude,
        if (pos != null) 'longitude': pos.longitude,
        if (pos != null) 'accuracy': pos.accuracy,
      };
      await widget.ctx.api.post('/hrms/attendance/biometric-punch', body: body);
      if (mounted) showSnack(context, 'Biometric $direction recorded (mobile test mode).');
      await _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } catch (e) {
      if (mounted) showSnack(context, 'Biometric error: $e', error: true);
    } finally {
      if (mounted) setState(() => _bioPunching = false);
    }
  }

  bool _isCurrentlyIn(Map<String, dynamic> t) {
    final sessions = (t['today_sessions'] is List ? t['today_sessions'] as List : const []).whereType<Map>().toList();
    if (sessions.isNotEmpty) {
      return sessions.last['is_open'] == true;
    }
    return t['punched_in'] == true && t['punched_out'] != true;
  }

  @override
  Widget build(BuildContext context) {
    final t = _today;
    final logs = t != null && t['today_logs'] is List
        ? (t['today_logs'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];

    return Scaffold(
      appBar: AppBar(title: const Text('Attendance'), actions: [
        if (widget.ctx.isHrmsApprover('attendance'))
          IconButton(
            tooltip: 'Approvals',
            icon: const Icon(Icons.fact_check_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => HrmsApprovalsScreen(ctx: widget.ctx, initialTab: 1)),
            ),
          ),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
                if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
                if (t != null) _todayCard(t),
                if (t != null && logs.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _timelineCard(t, logs),
                ],
                const SizedBox(height: 16),
                Row(children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () {
                      setState(() => _month = DateTime(_month.year, _month.month - 1));
                      _load();
                    },
                  ),
                  Expanded(child: Text('${_monthName(_month.month)} ${_month.year}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: DateTime(_month.year, _month.month + 1).isAfter(DateTime.now())
                        ? null
                        : () {
                            setState(() => _month = DateTime(_month.year, _month.month + 1));
                            _load();
                          },
                  ),
                ]),
                for (final d in _days)
                  Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 16,
                        backgroundColor: statusColor(_dayStatus(d)).withValues(alpha: 0.15),
                        child: Text('${d['day_number'] ?? ''}', style: TextStyle(fontSize: 12, color: statusColor(_dayStatus(d)))),
                      ),
                      title: Text('${d['day_name'] ?? ''}  ·  ${Fmt.label('${d['status'] ?? ''}'.toLowerCase())}${d['holiday_name'] != null ? ' (${d['holiday_name']})' : ''}${d['leave_type_name'] != null ? ' (${d['leave_type_name']})' : ''}'),
                      subtitle: d['punch_in'] == null
                          ? null
                          : Text('${_time(d['punch_in'])} → ${d['punch_out'] == null ? '—' : _time(d['punch_out'])}${toInt(d['late_minutes']) > 0 ? '  ·  late ${d['late_minutes']} min' : ''}'),
                      trailing: d['regularization_status'] != null && '${d['regularization_status']}' != 'NONE'
                          ? StatusChip('${d['regularization_status']}'.toLowerCase(), label: Fmt.label('${d['regularization_status']}'.toLowerCase()))
                          : (d['is_irregular'] == true ? const Icon(Icons.warning_amber, color: AppColors.warning, size: 20) : null),
                      onTap: d['can_regularize'] == true || d['is_irregular'] == true || '${d['status']}'.toUpperCase().contains('ABSENT') || '${d['status']}'.toUpperCase().contains('MISSING')
                          ? () async {
                              if (await requestRegularization(context, widget.ctx, d)) _load();
                            }
                          : null,
                    ),
                  ),
              ]),
            ),
    );
  }

  Widget _todayCard(Map<String, dynamic> t) {
    final inDone = t['punched_in'] == true;
    final outDone = t['punched_out'] == true;
    final currentlyIn = _isCurrentlyIn(t);
    final office = t['assigned_office'] is Map ? (t['assigned_office'] as Map)['name'] : t['office_name'];
    final mode = '${t['attendance_mode'] ?? 'BIOMETRIC_OR_GEOFENCE'}';
    final canMobileBio = t['can_mobile_biometric_punch'] == true;
    final geofenceAllowed = mode != 'BIOMETRIC_ONLY';
    final inSource = t['punch_in_source'] != null ? _sourceLabel('${t['punch_in_source']}') : null;
    final insideMins = toInt(t['total_inside_minutes']);
    final outsideMins = toInt(t['total_outside_minutes']);
    final punchCount = toInt(t['punch_count']);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Today · ${Fmt.date(t['attendance_date'])}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            if (inSource != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: AppColors.slate100, borderRadius: BorderRadius.circular(12)),
                child: Text(inSource, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.slate700)),
              ),
          ]),
          if (office != null) Text('Office: $office', style: const TextStyle(color: AppColors.slate500)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _stat('First IN', inDone ? _time(t['punch_in']) : '—')),
            Expanded(child: _stat('Last OUT', outDone ? _time(t['punch_out']) : '—')),
            Expanded(child: _stat('Worked', '${t['total_hours'] ?? '0h 00m'}')),
          ]),
          if (punchCount > 0) ...[
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: _stat('Inside', _fmtMins(insideMins))),
              Expanded(child: _stat('Out / Break', _fmtMins(outsideMins))),
              Expanded(child: _stat('Punches', '$punchCount')),
            ]),
          ],
          if (toInt(t['late_minutes']) > 0)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('Late by ${t['late_minutes']} min', style: const TextStyle(color: AppColors.warning))),
          if (t['has_unpaired_punch'] == true)
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('Unpaired IN/OUT swipe detected today.', style: TextStyle(color: AppColors.danger, fontSize: 12))),
          if (_gpsNote != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_gpsNote!, style: const TextStyle(color: AppColors.info))),
          const SizedBox(height: 14),
          if (canMobileBio) ...[
            FilledButton.icon(
              style: currentlyIn ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
              icon: _bioPunching
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.fingerprint),
              label: Text(currentlyIn ? 'Fingerprint Punch OUT (Test)' : 'Fingerprint Punch IN (Test)'),
              onPressed: (_bioPunching || _punching) ? null : () => _biometricPunch(currentlyIn ? 'OUT' : 'IN'),
            ),
            const SizedBox(height: 8),
          ],
          if (geofenceAllowed && !outDone)
            OutlinedButton.icon(
              icon: _punching
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(inDone ? Icons.logout : Icons.location_on_outlined),
              label: Text(inDone ? 'Geofence Punch OUT' : 'Geofence Punch IN (Office GPS)'),
              onPressed: (_punching || _bioPunching) ? null : () => _punch(!inDone),
            )
          else if (!canMobileBio && outDone)
            const Text('Attendance complete for today.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.success, fontWeight: FontWeight.w600)),
          if (!canMobileBio && mode == 'BIOMETRIC_ONLY')
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Use your assigned office biometric machine to punch IN / OUT.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.slate500, fontSize: 12)),
            ),
        ]),
      ),
    );
  }

  Widget _timelineCard(Map<String, dynamic> t, List<Map<String, dynamic>> logs) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text("Today's IN / OUT Logs (${logs.length})", style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 8),
            for (final l in logs)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Icon(
                    '${l['resolved_direction'] ?? l['direction']}' == 'IN' ? Icons.login : Icons.logout,
                    size: 16,
                    color: '${l['access_result']}' == 'DENIED'
                        ? AppColors.danger
                        : ('${l['resolved_direction'] ?? l['direction']}' == 'IN' ? AppColors.success : AppColors.info),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${_time(l['event_time'])}  ·  ${l['resolved_direction'] ?? l['direction']}  ·  ${_sourceLabel('${l['source']}')}',
                      style: TextStyle(fontSize: 12.5, color: l['is_debounced'] == true ? AppColors.slate400 : AppColors.slate800),
                    ),
                  ),
                  if ('${l['access_result']}' == 'DENIED')
                    const Text('DENIED', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.danger)),
                ]),
              ),
          ]),
        ),
      );

  Widget _stat(String label, String value) => Column(children: [
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
      ]);

  String _sourceLabel(String src) {
    switch (src.toUpperCase()) {
      case 'BIOMETRIC_TERMINAL':
        return 'Biometric Machine';
      case 'MOBILE_BIOMETRIC':
        return 'Mobile FP (Test)';
      case 'GEOFENCE':
        return 'Geofence';
      case 'REGULARIZATION':
        return 'Regularized';
      default:
        return src;
    }
  }

  String _fmtMins(int mins) => '${mins ~/ 60}h ${(mins % 60).toString().padLeft(2, '0')}m';

  String _dayStatus(Map d) {
    final s = '${d['status'] ?? ''}'.toUpperCase();
    if (s.contains('ABSENT')) return 'cancel';
    if (s.contains('PRESENT')) return 'completed';
    if (s.contains('LEAVE') || s.contains('HALF')) return 'pending';
    if (s.contains('HOLIDAY') || s.contains('WEEK')) return 'approved';
    return 'neutral';
  }

  String _time(dynamic v) {
    final d = Fmt.parseDate(v);
    if (d == null) return '—';
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  String _monthName(int m) => const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][m - 1];
}
