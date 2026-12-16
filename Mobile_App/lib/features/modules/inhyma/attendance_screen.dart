import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';
import 'forms/hrms_forms.dart';

/// Inhyma › HRMS › Attendance — today's status, GPS punch in / out (the server checks the geofence,
/// shift policy and the 100 m accuracy limit exactly as for the web), and the month calendar.
/// Endpoints: GET /hrms/attendance/today, POST /hrms/attendance/punch-in|punch-out, GET /hrms/attendance/calendar.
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
        _days = (results[1] is List ? results[1] as List : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList().reversed.toList();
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
        final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 15)));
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
      if (mounted) showSnack(context, punchIn ? 'Punched in.' : 'Punched out.');
      await _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _punching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _today;
    return Scaffold(
      appBar: AppBar(title: const Text('Attendance'), actions: [
        if (widget.ctx.isHrmsApprover('attendance'))
          IconButton(tooltip: 'Approvals', icon: const Icon(Icons.fact_check_outlined), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => HrmsApprovalsScreen(ctx: widget.ctx, initialTab: 1)))),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
                if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
                if (t != null) _todayCard(t),
                const SizedBox(height: 16),
                Row(children: [
                  IconButton(icon: const Icon(Icons.chevron_left), onPressed: () { setState(() => _month = DateTime(_month.year, _month.month - 1)); _load(); }),
                  Expanded(child: Text('${_monthName(_month.month)} ${_month.year}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: DateTime(_month.year, _month.month + 1).isAfter(DateTime.now()) ? null : () { setState(() => _month = DateTime(_month.year, _month.month + 1)); _load(); },
                  ),
                ]),
                for (final d in _days)
                  Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      dense: true,
                      leading: CircleAvatar(radius: 16, backgroundColor: statusColor(_dayStatus(d)).withValues(alpha: 0.15), child: Text('${d['day_number'] ?? ''}', style: TextStyle(fontSize: 12, color: statusColor(_dayStatus(d))))),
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
    final office = t['assigned_office'] is Map ? (t['assigned_office'] as Map)['name'] : t['office_name'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Today · ${Fmt.date(t['attendance_date'])}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          if (office != null) Text('Office: $office', style: const TextStyle(color: AppColors.slate500)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _stat('Punch in', inDone ? _time(t['punch_in']) : '—')),
            Expanded(child: _stat('Punch out', outDone ? _time(t['punch_out']) : '—')),
            Expanded(child: _stat('Worked', '${t['total_hours'] ?? '0h 00m'}')),
          ]),
          if (toInt(t['late_minutes']) > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Late by ${t['late_minutes']} min', style: const TextStyle(color: AppColors.warning))),
          if (_gpsNote != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_gpsNote!, style: const TextStyle(color: AppColors.info))),
          const SizedBox(height: 14),
          if (!outDone)
            FilledButton.icon(
              style: inDone ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
              icon: _punching ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : Icon(inDone ? Icons.logout : Icons.login),
              label: Text(inDone ? 'Punch out' : 'Punch in'),
              onPressed: _punching ? null : () => _punch(!inDone),
            )
          else
            const Text('Attendance complete for today.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.success, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }

  Widget _stat(String label, String value) => Column(children: [
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
      ]);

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
