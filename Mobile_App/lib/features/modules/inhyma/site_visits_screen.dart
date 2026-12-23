import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';

/// Shared GPS helper: permission + best-of-3 fix (server accepts accuracy up to 100 m).
Future<Position?> currentFix(BuildContext context) async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    if (context.mounted) showSnack(context, 'Turn on Location (GPS) first.', error: true);
    await Geolocator.openLocationSettings();
    return null;
  }
  var perm = await Geolocator.checkPermission();
  if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
  if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
    if (context.mounted) showSnack(context, 'Location permission is required.', error: true);
    return null;
  }
  Position? best;
  for (var i = 0; i < 3; i++) {
    try {
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 15)));
      if (best == null || p.accuracy < best.accuracy) best = p;
      if (best.accuracy <= 30) break;
    } catch (_) {}
  }
  if (best == null || best.accuracy > 100) {
    if (context.mounted) showSnack(context, 'Could not get an accurate location (needs 100 m or better). Try in an open area.', error: true);
    return null;
  }
  return best;
}

Map<String, dynamic> fixJson(Position p) => {
      'latitude': p.latitude,
      'longitude': p.longitude,
      'accuracy': p.accuracy.clamp(0, 100),
      'gps_timestamp': p.timestamp.toUtc().toIso8601String(),
    };

/// Live tracking: GPS points are buffered and uploaded every 30 s to /hrms/tracking/points (the same
/// endpoint and cadence as the web tracker).  On Android it runs as a foreground service with a visible
/// notification so it keeps working with the screen off; iOS keeps updating while the app is in use
/// (see README for the background mode).
class LiveTracker {
  LiveTracker._();
  static final instance = LiveTracker._();

  final ValueNotifier<String?> sessionId = ValueNotifier(null);
  StreamSubscription<Position>? _sub;
  Timer? _timer;
  final List<Map<String, dynamic>> _buffer = [];
  ErpContext? _ctx;
  int uploaded = 0;

  bool get active => sessionId.value != null;

  Future<void> resume(ErpContext ctx) async {
    try {
      final d = await ctx.api.get('/hrms/tracking/active');
      final id = d is Map ? (d['id'] ?? d['session_id']) : null;
      if (id != null && !active) _begin(ctx, '$id');
    } on ApiException {
      // no active session
    }
  }

  Future<void> start(ErpContext ctx, Position start, {String? siteVisitId}) async {
    final d = await ctx.api.post('/hrms/tracking/start', body: {
      if (siteVisitId != null) 'site_visit_id': siteVisitId,
      'start_location': {'latitude': start.latitude, 'longitude': start.longitude, 'accuracy': start.accuracy},
    });
    final id = d is Map ? (d['id'] ?? d['session_id']) : null;
    if (id == null) throw ApiException(message: 'Tracking could not be started.');
    _begin(ctx, '$id');
  }

  void _begin(ErpContext ctx, String id) {
    _ctx = ctx;
    sessionId.value = id;
    final LocationSettings settings = defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 25,
            intervalDuration: const Duration(seconds: 30),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'Live tracking is on',
              notificationText: 'Your route is shared with your company for this visit.',
              enableWakeLock: true,
            ),
          )
        : defaultTargetPlatform == TargetPlatform.iOS
            ? AppleSettings(accuracy: LocationAccuracy.high, distanceFilter: 25, allowBackgroundLocationUpdates: true, showBackgroundLocationIndicator: true, pauseLocationUpdatesAutomatically: false)
            : const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 25);
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen((p) {
      if (p.accuracy <= 100) {
        _buffer.add({'latitude': p.latitude, 'longitude': p.longitude, 'accuracy': p.accuracy, 'recorded_at': p.timestamp.toUtc().toIso8601String()});
      }
    });
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _flush());
  }

  Future<void> _flush() async {
    final ctx = _ctx;
    final id = sessionId.value;
    if (ctx == null || id == null || _buffer.isEmpty) return;
    final batch = List<Map<String, dynamic>>.from(_buffer);
    try {
      await ctx.api.post('/hrms/tracking/points', body: {'session_id': id, 'points': batch});
      _buffer.removeRange(0, batch.length);
      uploaded += batch.length;
    } on ApiException {
      // keep buffered points; retried on the next tick (offline-safe)
    }
  }

  Future<void> stop(Position? end) async {
    final ctx = _ctx;
    final id = sessionId.value;
    await _sub?.cancel();
    _timer?.cancel();
    _sub = null;
    _timer = null;
    await _flush();
    if (ctx != null && id != null) {
      await ctx.api.post('/hrms/tracking/$id/stop', body: {
        if (end != null) 'end_location': {'latitude': end.latitude, 'longitude': end.longitude, 'accuracy': end.accuracy},
      });
    }
    _buffer.clear();
    sessionId.value = null;
  }
}

/// Inhyma › HRMS › Site Visit — today's / upcoming visits, plan a visit, GPS check-in / check-out and live tracking.
class SiteVisitsScreen extends StatefulWidget {
  const SiteVisitsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<SiteVisitsScreen> createState() => _SiteVisitsScreenState();
}

class _SiteVisitsScreenState extends State<SiteVisitsScreen> {
  int _tick = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    LiveTracker.instance.resume(widget.ctx);
  }

  Future<void> _visitAction(Map<String, dynamic> v, String action) async {
    setState(() => _busy = true);
    try {
      final p = await currentFix(context);
      if (p == null) return;
      await widget.ctx.api.post('/hrms/site-visits/${v['id']}/$action', body: fixJson(p));
      if (action == 'check-in' && !LiveTracker.instance.active && mounted) {
        final track = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: const Text('Start live tracking?'),
            content: const Text('Shares your route during this visit, like the web tracker. You can stop it any time.'),
            actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Not now')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Start'))],
          ),
        );
        if (track == true) await LiveTracker.instance.start(widget.ctx, p, siteVisitId: '${v['id']}');
      }
      if (action == 'check-out' && LiveTracker.instance.active) await LiveTracker.instance.stop(p);
      if (mounted) {
        showSnack(context, action == 'check-in' ? 'Checked in.' : 'Checked out.');
        setState(() => _tick++);
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleTracking() async {
    setState(() => _busy = true);
    try {
      final p = await currentFix(context);
      if (LiveTracker.instance.active) {
        await LiveTracker.instance.stop(p);
      } else if (p != null) {
        await LiveTracker.instance.start(widget.ctx, p);
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _plan() async {
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _PlanVisitSheet(ctx: widget.ctx));
    if (ok == true) setState(() => _tick++);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Site Visits')),
      floatingActionButton: FloatingActionButton.extended(onPressed: _plan, icon: const Icon(Icons.add_location_alt_outlined), label: const Text('Plan visit')),
      body: PagedList<Map<String, dynamic>>(
        filterKey: _tick,
        searchHint: 'Search customer / site…',
        emptyTitle: 'No site visits',
        header: ValueListenableBuilder<String?>(
          valueListenable: LiveTracker.instance.sessionId,
          builder: (context, id, _) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Card(
              color: id == null ? null : AppColors.success.withValues(alpha: 0.08),
              child: ListTile(
                leading: Icon(id == null ? Icons.location_off_outlined : Icons.my_location, color: id == null ? AppColors.slate500 : AppColors.success),
                title: Text(id == null ? 'Live tracking is off' : 'Live tracking is on'),
                subtitle: Text(id == null ? 'Starts automatically when you check in (optional).' : 'Points upload every 30 seconds.'),
                trailing: TextButton(onPressed: _busy ? null : _toggleTracking, child: Text(id == null ? 'Start' : 'Stop')),
              ),
            ),
          ),
        ),
        loader: (page, search, cancel) async {
          final d = await widget.ctx.api.get('/hrms/site-visits', query: {'search': search}, cancel: cancel);
          final list = d is List ? d : (d is Map ? (d['items'] ?? const []) : const []);
          return pageOf(page == 1 ? list as List : const [], page: 1, pageSize: 1000, total: (list as List).length);
        },
        itemBuilder: (context, v) {
          final st = '${v['status'] ?? ''}'.toLowerCase();
          final checkedIn = v['check_in_time'] != null;
          final checkedOut = v['check_out_time'] != null;
          return RecordCard(
            title: '${Fmt.text(v['customer_name'])}${v['customer_site_name'] != null ? ' · ${v['customer_site_name']}' : ''}',
            trailing: StatusChip(st),
            lines: [
              MetaLine(Icons.event_outlined, '${Fmt.date(v['visit_date'])}${v['planned_start_time'] != null ? '  ·  ${v['planned_start_time']}${v['planned_end_time'] != null ? '–${v['planned_end_time']}' : ''}' : ''}'),
              if (v['site_address'] != null) MetaLine(Icons.location_on_outlined, '${v['site_address']}'),
              if (v['employee_name'] != null) MetaLine(Icons.person_outline, '${v['employee_name']}'),
              if (checkedIn) MetaLine(Icons.login, 'In ${Fmt.dateTime(v['check_in_time'])}${checkedOut ? '  ·  Out ${Fmt.dateTime(v['check_out_time'])}' : ''}'),
            ],
            footer: checkedOut || st.contains('cancel')
                ? null
                : Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    if (!checkedIn)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () async {
                                try {
                                  await widget.ctx.api.post('/hrms/site-visits/${v['id']}/cancel', body: const {});
                                  if (mounted) setState(() => _tick++);
                                } on ApiException catch (e) {
                                  if (context.mounted) showSnack(context, e.message, error: true);
                                }
                              },
                        child: const Text('Cancel visit'),
                      ),
                    FilledButton.tonalIcon(
                      icon: Icon(checkedIn ? Icons.logout : Icons.login),
                      label: Text(checkedIn ? 'Check out' : 'Check in'),
                      onPressed: _busy ? null : () => _visitAction(v, checkedIn ? 'check-out' : 'check-in'),
                    ),
                  ]),
          );
        },
      ),
    );
  }
}

class _PlanVisitSheet extends StatefulWidget {
  const _PlanVisitSheet({required this.ctx});
  final ErpContext ctx;
  @override
  State<_PlanVisitSheet> createState() => _PlanVisitSheetState();
}

class _PlanVisitSheetState extends State<_PlanVisitSheet> {
  final _customer = TextEditingController();
  final _site = TextEditingController();
  final _address = TextEditingController();
  final _notes = TextEditingController();
  DateTime _date = DateTime.now();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_customer, _site, _address, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_customer.text.trim().isEmpty) return setState(() => _error = 'Customer name is required.');
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.ctx.api.post('/hrms/site-visits', body: {
        'customer_name': _customer.text.trim(),
        if (_site.text.trim().isNotEmpty) 'customer_site_name': _site.text.trim(),
        if (_address.text.trim().isNotEmpty) 'site_address': _address.text.trim(),
        'visit_date': Fmt.apiDate(_date),
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Plan a site visit', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 12),
              if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
              TextField(controller: _customer, decoration: const InputDecoration(labelText: 'Customer name *')),
              const SizedBox(height: 12),
              TextField(controller: _site, decoration: const InputDecoration(labelText: 'Site name')),
              const SizedBox(height: 12),
              TextField(controller: _address, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'Site address')),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.event),
                label: Text('Visit date: ${Fmt.date(_date.toIso8601String())}'),
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(context: context, firstDate: now.subtract(const Duration(days: 7)), lastDate: now.add(const Duration(days: 180)), initialDate: _date);
                  if (d != null) setState(() => _date = d);
                },
              ),
              const SizedBox(height: 12),
              TextField(controller: _notes, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Notes')),
              const SizedBox(height: 16),
              FilledButton(onPressed: _saving ? null : _save, child: const Text('Save visit')),
            ]),
          ),
        ),
      );
}
