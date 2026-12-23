import 'package:flutter_test/flutter_test.dart';
import 'package:erp_mobile/features/modules/common/master_catalog.dart';
import 'package:erp_mobile/features/modules/common/master_kit.dart';

void main() {
  group('master engine helpers', () {
    test('active state from is_active or status', () {
      expect(isActiveRow({'is_active': true}), isTrue);
      expect(isActiveRow({'status': 'INACTIVE'}), isFalse);
      expect(isActiveRow({'status': 'active'}), isTrue);
      expect(isActiveRow({'name': 'x'}), isNull);
    });

    test('lookup fields read the server-provided name', () {
      const f = MasterField('category_id', 'Category', type: MF.lookup);
      expect(displayValue({'category_id': 'c1', 'category_name': 'Pumps'}, f), 'Pumps');
      expect(displayValue({'category_id': 'c1', 'category': {'name': 'Valves'}}, f), 'Valves');
    });

    test('form body drops empty optional fields on create and clears them on edit', () {
      const fields = [
        MasterField('name', 'Name', required: true),
        MasterField('code', 'Code'),
        MasterField('gst_percent', 'GST', type: MF.number),
        MasterField('is_primary', 'Primary', type: MF.boolean),
      ];
      final create = FieldValues(fields, null);
      create.text['name']!.text = ' Main ';
      create.text['gst_percent']!.text = '18';
      expect(create.body(fields, editing: false), {'name': 'Main', 'gst_percent': 18.0, 'is_primary': false});
      final edit = FieldValues(fields, {'name': 'A', 'code': 'X'});
      edit.text['code']!.text = '';
      expect(edit.body(fields, editing: true)['code'], isNull);
      expect(edit.body(fields, editing: true).containsKey('code'), isTrue);
    });
  });

  group('catalog matches the backend', () {
    test('every Inhyma and Yinglima master has a name-like required field', () {
      for (final c in [...inhymaMasters.values, ...yinglimaMasters.values]) {
        expect(c.fields.any((f) => f.required), isTrue, reason: c.title);
        expect(c.path.startsWith('/masters/'), isTrue, reason: c.title);
      }
    });

    test('PUT-only Inhyma masters are updated with PUT', () {
      for (final key in ['masters-banks', 'masters-warehouses', 'masters-billing-company', 'masters-payment-terms', 'masters-districts']) {
        expect(inhymaMasters[key]!.updateMethod, 'PUT', reason: key);
      }
    });

    test('generated codes follow the web rules', () {
      final body = inhymaMasters['masters-uom']!.prepare!({'name': 'Kilo gram'}, null);
      expect(body['code'], 'KILO_GRAM');
      final st = inhymaMasters['masters-supplier-types']!.prepare!({'name': 'Local Dealer'}, null);
      expect(st['code'], 'ST-LOCAL_DEALER');
    });
  });
}
