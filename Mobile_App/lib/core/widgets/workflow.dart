import '../../features/auth/state/session_state.dart';

/// Configured workflow (`common/workflow.py`): `{status: {label, next, perm_to, reason_required_to, …}}`,
/// in the configured order.  Shared by Sale Orders and Proforma Invoices.
class WorkflowRules {
  const WorkflowRules(this.rules);
  final Map<String, Map<String, dynamic>> rules;

  static WorkflowRules? from(dynamic raw) {
    if (raw is! Map || raw.isEmpty) return null;
    return WorkflowRules({for (final e in raw.entries) '${e.key}': Map<String, dynamic>.from((e.value ?? const {}) as Map)});
  }

  String label(String status) => '${rules[status]?['label'] ?? status}';

  List<String> next(String current) {
    final n = rules[current]?['next'];
    return n is List ? n.map((e) => '$e').toList() : const [];
  }

  bool reasonRequired(String current, String target) {
    final r = rules[current]?['reason_required_to'];
    return r is List && r.map((e) => '$e').contains(target);
  }

  /// Same rule as check_transition: administrators, or holders of perm_to[target] when one is set.
  bool allowed(ErpContext ctx, String current, String target, {required String adminPermission}) {
    if (ctx.isSuperAdmin || ctx.can(adminPermission)) return true;
    final perms = rules[current]?['perm_to'];
    if (perms is Map && perms[target] != null) return ctx.can('${perms[target]}');
    return true;
  }
}
