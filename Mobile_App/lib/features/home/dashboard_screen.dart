import 'package:flutter/material.dart';

import '../../core/widgets/common.dart';
import '../auth/state/session_state.dart';
import 'dashboard_cards.dart';

/// The "Dashboard" menu entry: the same KPI tiles as the home screen, full screen, pull to refresh.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _tick = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('${widget.ctx.target.name} dashboard')),
        body: RefreshIndicator(
          onRefresh: () async => setState(() => _tick++),
          child: ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            DashboardCards(ctx: widget.ctx, refreshTick: _tick),
            const SizedBox(height: 12),
            const InfoBanner(icon: Icons.touch_app_outlined, text: 'Tap a tile to open that module.', color: Colors.blueGrey),
          ]),
        ),
      );
}
