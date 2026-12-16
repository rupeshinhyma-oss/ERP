import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// Same presets, labels and order as the web (src/lib/dateRanges.ts).
enum RangePreset { all, today, last7, next7, thisMonth, nextMonth, custom }

const rangePresetLabels = {
  RangePreset.all: 'All dates',
  RangePreset.today: 'Today',
  RangePreset.last7: 'Last 7 days',
  RangePreset.next7: 'Next 7 days',
  RangePreset.thisMonth: 'This Month',
  RangePreset.nextMonth: 'Next Month',
  RangePreset.custom: 'Custom Range',
};

class DateFilter {
  const DateFilter({this.preset = RangePreset.all, this.from, this.to});
  final RangePreset preset;
  final DateTime? from;
  final DateTime? to;

  static const empty = DateFilter();

  /// Resolved range (null = no date filtering), exactly like presetRange() on the web.
  DateTimeRange? resolve([DateTime? today]) {
    final now = today ?? DateTime.now();
    final t = DateTime(now.year, now.month, now.day);
    switch (preset) {
      case RangePreset.all:
        return null;
      case RangePreset.today:
        return DateTimeRange(start: t, end: t);
      case RangePreset.last7:
        return DateTimeRange(start: t.subtract(const Duration(days: 6)), end: t);
      case RangePreset.next7:
        return DateTimeRange(start: t, end: t.add(const Duration(days: 6)));
      case RangePreset.thisMonth:
        return DateTimeRange(start: DateTime(t.year, t.month, 1), end: DateTime(t.year, t.month + 1, 0));
      case RangePreset.nextMonth:
        return DateTimeRange(start: DateTime(t.year, t.month + 1, 1), end: DateTime(t.year, t.month + 2, 0));
      case RangePreset.custom:
        if (from == null && to == null) return null;
        return DateTimeRange(start: from ?? DateTime(2000), end: to ?? DateTime(2100));
    }
  }

  /// Query parameters in the format the list endpoints accept (YYYY-MM-DD).
  Map<String, String> toQuery({String fromKey = 'date_from', String toKey = 'date_to'}) {
    final r = resolve();
    if (r == null) return const {};
    final f = DateFormat('yyyy-MM-dd');
    return {
      if (preset != RangePreset.custom || from != null) fromKey: f.format(r.start),
      if (preset != RangePreset.custom || to != null) toKey: f.format(r.end),
    };
  }

  String get label {
    if (preset != RangePreset.custom) return rangePresetLabels[preset]!;
    final f = DateFormat('dd-MM-yyyy');
    return '${from == null ? '…' : f.format(from!)} → ${to == null ? '…' : f.format(to!)}';
  }
}

/// Chip that opens the preset picker (bottom sheet) + custom range calendar.
class DateRangeFilterChip extends StatelessWidget {
  const DateRangeFilterChip({super.key, required this.value, required this.onChanged});
  final DateFilter value;
  final ValueChanged<DateFilter> onChanged;

  Future<void> _pick(BuildContext context) async {
    final choice = await showModalBottomSheet<RangePreset>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final p in RangePreset.values)
            ListTile(
              title: Text(rangePresetLabels[p]!),
              trailing: p == value.preset ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(ctx, p),
            ),
        ]),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice != RangePreset.custom) {
      onChanged(DateFilter(preset: choice));
      return;
    }
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 5),
      initialDateRange: value.preset == RangePreset.custom && value.from != null && value.to != null
          ? DateTimeRange(start: value.from!, end: value.to!)
          : null,
    );
    if (range != null) onChanged(DateFilter(preset: RangePreset.custom, from: range.start, to: range.end));
  }

  @override
  Widget build(BuildContext context) => InputChip(
        avatar: const Icon(Icons.date_range, size: 18),
        label: Text(value.label),
        selected: value.preset != RangePreset.all,
        onPressed: () => _pick(context),
        onDeleted: value.preset == RangePreset.all ? null : () => onChanged(DateFilter.empty),
      );
}
