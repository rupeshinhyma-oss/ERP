/// Semantic-ish version comparison ("1.2.10" > "1.2.9"); non-numeric parts count as 0.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v.split(RegExp(r'[.+\-]')).take(3).map((p) => int.tryParse(p) ?? 0).toList();
  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

enum UpdateNeed { none, optional, required }

UpdateNeed updateNeed({required String current, required String minSupported, required String latest}) {
  if (minSupported.isNotEmpty && compareVersions(current, minSupported) < 0) return UpdateNeed.required;
  if (latest.isNotEmpty && compareVersions(current, latest) < 0) return UpdateNeed.optional;
  return UpdateNeed.none;
}
