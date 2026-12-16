import 'package:erp_mobile/core/network/offline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cache keys ignore empty params and parameter order', () {
    final a = OfflineStore.keyFor('inhyma', '/companies', {'search': '', 'page': 1, 'grade': 'A'});
    final b = OfflineStore.keyFor('inhyma', '/companies', {'grade': 'A', 'page': 1});
    expect(a, b);
    expect(OfflineStore.keyFor('yinglima', '/companies', {'page': 1}) == OfflineStore.keyFor('inhyma', '/companies', {'page': 1}), isFalse);
  });

  test('queued write labels hide ids', () {
    final w = QueuedWrite(
      id: '1',
      erpKey: 'inhyma',
      method: 'PATCH',
      path: '/technical-tasks/3f2b8a8e-1c2d-4e5f-8a9b-0c1d2e3f4a5b/status',
      createdAt: DateTime(2026),
    );
    expect(w.label, 'PATCH /technical-tasks/…/status');
    expect(QueuedWrite.fromJson(w.toJson()).path, w.path);
  });
}
