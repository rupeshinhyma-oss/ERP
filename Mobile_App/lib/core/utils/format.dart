import 'package:intl/intl.dart';

/// Formatting shared by every module (web shows dates as DD-MM-YYYY and Indian money grouping).
class Fmt {
  Fmt._();
  static final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  static final _money0 = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
  static final _qty = NumberFormat.decimalPattern('en_IN');
  static final _date = DateFormat('dd-MM-yyyy');
  static final _dateTime = DateFormat('dd-MM-yyyy hh:mm a');
  static final _api = DateFormat('yyyy-MM-dd');

  static double? num_(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'.replaceAll(',', '')));

  static String money(dynamic v, {String? currency, bool whole = false}) {
    final n = num_(v);
    if (n == null) return '-';
    if (currency != null && currency.isNotEmpty && currency.toUpperCase() != 'INR') {
      return '${currency.toUpperCase()} ${NumberFormat('#,##0.00').format(n)}';
    }
    return (whole ? _money0 : _money).format(n);
  }

  static String qty(dynamic v) {
    final n = num_(v);
    if (n == null) return '-';
    return _qty.format(n == n.roundToDouble() ? n.toInt() : n);
  }

  static DateTime? parseDate(dynamic v) {
    if (v == null) return null;
    final s = '$v'.trim();
    if (s.isEmpty) return null;
    final dmy = RegExp(r'^(\d{1,2})-(\d{1,2})-(\d{4})$').firstMatch(s);
    if (dmy != null) return DateTime(int.parse(dmy[3]!), int.parse(dmy[2]!), int.parse(dmy[1]!));
    return DateTime.tryParse(s)?.toLocal();
  }

  static String date(dynamic v) {
    final d = parseDate(v);
    return d == null ? (v == null || '$v'.isEmpty ? '-' : '$v') : _date.format(d);
  }

  static String dateTime(dynamic v) {
    final d = parseDate(v);
    return d == null ? '-' : _dateTime.format(d);
  }

  static String apiDate(DateTime d) => _api.format(d);

  /// "sales_confirmed" -> "Sales Confirmed"
  static String label(String? raw) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) return '-';
    return s.replaceAll('_', ' ').split(' ').where((w) => w.isNotEmpty).map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
  }

  static String text(dynamic v) {
    if (v == null) return '-';
    final s = '$v'.trim();
    return s.isEmpty || s == 'null' ? '-' : s;
  }
}
