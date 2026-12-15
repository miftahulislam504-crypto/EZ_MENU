import 'package:ez_menu/features/order_settings/order_settings_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OrderRulesInput', () {
    test('the defaults are valid', () {
      expect(const OrderRulesInput().validate(), isEmpty);
    });

    test('fromRow reads every column', () {
      final input = OrderRulesInput.fromRow({
        'ordering_enabled': true,
        'dine_in_enabled': true,
        'takeaway_enabled': false,
        'delivery_enabled': true,
        'acceptance_mode': 'auto',
        'prep_time_min': 25,
        'min_order_amount': '150.50',
        'require_name_dine_in': true,
        'require_phone_dine_in': false,
        'tax_label': 'VAT',
        'tax_rate': 7.5,
        'tax_mode': 'inclusive',
        'tax_registration_no': 'BIN 123',
        'service_charge_rate': 10,
        'service_charge_types': ['dine_in', 'delivery', 'space'],
        'allow_scheduled': false,
        'schedule_lead_min': 45,
        'schedule_max_days': 3,
        'customer_can_cancel': false,
        'pending_alert_min': 8,
        'notify_sms': true,
        'notify_email': true,
        'receipt_header_en': 'Hello',
        'receipt_footer_bn': 'ধন্যবাদ',
      });
      expect(input.enabledTypes, ['dine_in', 'delivery']);
      expect(input.acceptanceMode, 'auto');
      expect(input.prepTime, '25');
      expect(input.minOrder, '150.5');
      expect(input.taxRate, '7.5');
      expect(input.taxMode, 'inclusive');
      expect(input.taxRegistration, 'BIN 123');
      expect(input.serviceTypes, ['dine_in', 'delivery']);
      expect(input.allowScheduled, isFalse);
      expect(input.scheduleMaxDays, '3');
      expect(input.pendingAlertMin, '8');
      expect(input.notifySms && input.notifyEmail, isTrue);
      expect(input.headerEn, 'Hello');
      expect(input.footerBn, 'ধন্যবাদ');
      expect(input.validate(), isEmpty);
    });

    test('a row with nothing in it still gives a usable form', () {
      final input = OrderRulesInput.fromRow(const {});
      expect(input.prepTime, '20');
      expect(input.pendingAlertMin, '5');
      expect(input.taxLabel, 'VAT');
      expect(input.delivery, isFalse);
    });

    test('ordering on with no type on is refused', () {
      const input = OrderRulesInput(dineIn: false, takeaway: false, delivery: false);
      expect(input.validate().containsKey('types'), isTrue);
      expect(
        const OrderRulesInput(orderingEnabled: false, dineIn: false, takeaway: false).validate(),
        isEmpty,
      );
    });

    test('numbers are range checked', () {
      expect(const OrderRulesInput(prepTime: '-1').validate().containsKey('prepTime'), isTrue);
      expect(const OrderRulesInput(prepTime: '601').validate().containsKey('prepTime'), isTrue);
      expect(const OrderRulesInput(prepTime: '12.5').validate().containsKey('prepTime'), isTrue);
      expect(const OrderRulesInput(prepTime: '').validate().containsKey('prepTime'), isTrue);
      expect(const OrderRulesInput(prepTime: '600').validate(), isEmpty);
      expect(const OrderRulesInput(minOrder: '-5').validate().containsKey('minOrder'), isTrue);
      expect(const OrderRulesInput(taxRate: '101').validate().containsKey('taxRate'), isTrue);
      expect(const OrderRulesInput(taxRate: '100').validate(), isEmpty);
      expect(const OrderRulesInput(serviceRate: 'ten').validate().containsKey('serviceRate'), isTrue);
      expect(const OrderRulesInput(scheduleLead: '1441').validate().containsKey('scheduleLead'), isTrue);
      expect(const OrderRulesInput(scheduleMaxDays: '0').validate().containsKey('scheduleMaxDays'), isTrue);
      expect(const OrderRulesInput(scheduleMaxDays: '15').validate().containsKey('scheduleMaxDays'), isTrue);
      expect(const OrderRulesInput(pendingAlertMin: '0').validate().containsKey('pendingAlertMin'), isTrue);
      expect(const OrderRulesInput(pendingAlertMin: '121').validate().containsKey('pendingAlertMin'), isTrue);
    });

    test('NaN and Infinity are not numbers', () {
      expect(const OrderRulesInput(taxRate: 'NaN').validate().containsKey('taxRate'), isTrue);
      expect(const OrderRulesInput(minOrder: 'Infinity').validate().containsKey('minOrder'), isTrue);
    });

    test('Bangla digits are read', () {
      final input = const OrderRulesInput(prepTime: '২৫', taxRate: '৭.৫');
      expect(input.validate(), isEmpty);
      final update = input.toUpdate();
      expect(update['prep_time_min'], 25);
      expect(update['tax_rate'], 7.5);
    });

    test('text lengths', () {
      expect(const OrderRulesInput(taxLabel: '').validate().containsKey('taxLabel'), isTrue);
      expect(OrderRulesInput(taxLabel: 'x' * 21).validate().containsKey('taxLabel'), isTrue);
      expect(OrderRulesInput(taxRegistration: 'x' * 61).validate().containsKey('taxRegistration'), isTrue);
      expect(OrderRulesInput(headerEn: 'x' * 201).validate().containsKey('headerEn'), isTrue);
      expect(OrderRulesInput(footerBn: 'x' * 301).validate().containsKey('footerBn'), isTrue);
      expect(OrderRulesInput(footerEn: 'x' * 300).validate(), isEmpty);
    });

    test('toUpdate writes only this screen columns, cleaned', () {
      const input = OrderRulesInput(
        delivery: true,
        acceptanceMode: 'auto',
        prepTime: ' 30 ',
        minOrder: '99.999',
        taxLabel: ' VAT ',
        taxRate: '5',
        taxRegistration: '  ',
        headerEn: '  Hello  ',
        serviceTypes: ['delivery', 'dine_in', 'bogus'],
      );
      final u = input.toUpdate();
      expect(u['delivery_enabled'], isTrue);
      expect(u['acceptance_mode'], 'auto');
      expect(u['prep_time_min'], 30);
      expect(u['min_order_amount'], 100.0);
      expect(u['tax_label'], 'VAT');
      expect(u['tax_registration_no'], isNull);
      expect(u['receipt_header_en'], 'Hello');
      expect(u['receipt_footer_en'], isNull);
      expect(u['service_charge_types'], ['dine_in', 'delivery']);
      expect(u.containsKey('cash_types'), isFalse);
      expect(u.containsKey('online_payment_enabled'), isFalse);
      expect(u.containsKey('delivery_default_charge'), isFalse);
      expect(u.containsKey('branch_id'), isFalse);
    });

    test('unknown modes fall back to the safe value', () {
      final u = const OrderRulesInput(acceptanceMode: 'weird', taxMode: 'odd').toUpdate();
      expect(u['acceptance_mode'], 'manual');
      expect(u['tax_mode'], 'exclusive');
    });

    test('selectColumns lists every column toUpdate writes', () {
      final columns = OrderRulesInput.selectColumns.split(',').map((e) => e.trim()).toSet();
      for (final key in const OrderRulesInput().toUpdate().keys) {
        expect(columns.contains(key), isTrue, reason: key);
      }
    });
  });

  group('PaymentRulesInput', () {
    const all = ['dine_in', 'takeaway', 'delivery'];

    test('the defaults are valid for every type', () {
      expect(const PaymentRulesInput().validate(enabledTypes: all), isEmpty);
    });

    test('a type with no way to pay is refused', () {
      const input = PaymentRulesInput(cashTypes: ['dine_in']);
      final errors = input.validate(enabledTypes: all);
      expect(errors['methods'], contains('Takeaway'));
      expect(errors['methods'], contains('Delivery'));
      expect(errors['methods'], contains('have no payment method'));
    });

    test('a type that is switched off needs no way to pay', () {
      const input = PaymentRulesInput(cashTypes: ['dine_in']);
      expect(input.validate(enabledTypes: ['dine_in']), isEmpty);
    });

    test('online payments make every type payable', () {
      const input = PaymentRulesInput(cashTypes: [], onlineEnabled: true);
      expect(input.validate(enabledTypes: all), isEmpty);
    });

    test('online required removes cash for that type', () {
      const input = PaymentRulesInput(onlineEnabled: true, onlineRequiredTypes: ['delivery']);
      expect(input.cashAvailableFor('delivery'), isFalse);
      expect(input.cashAvailableFor('dine_in'), isTrue);
      expect(input.payableFor('delivery'), isTrue);
    });

    test('online required without online is dropped when saving', () {
      const input = PaymentRulesInput(onlineEnabled: false, onlineRequiredTypes: ['delivery'], advancePercent: '30');
      final u = input.toUpdate();
      expect(u['online_required_types'], isEmpty);
      expect(u['advance_percent'], 0);
      expect(u['online_payment_enabled'], isFalse);
    });

    test('advance percent range', () {
      expect(const PaymentRulesInput(advancePercent: '100').validate(enabledTypes: all).containsKey('advancePercent'), isTrue);
      expect(const PaymentRulesInput(advancePercent: '-1').validate(enabledTypes: all).containsKey('advancePercent'), isTrue);
      expect(const PaymentRulesInput(advancePercent: '2.5').validate(enabledTypes: all).containsKey('advancePercent'), isTrue);
      expect(const PaymentRulesInput(advancePercent: '99', onlineEnabled: true).validate(enabledTypes: all), isEmpty);
    });

    test('warnings', () {
      expect(const PaymentRulesInput().warnings(gatewayReady: false), isEmpty);
      final w = const PaymentRulesInput(onlineEnabled: true).warnings(gatewayReady: false);
      expect(w.length, 1);
      expect(w.single, contains('gateway'));
      final r = const PaymentRulesInput(onlineEnabled: true, onlineRequiredTypes: ['delivery'])
          .warnings(gatewayReady: false);
      expect(r.length, 2);
      expect(r.last, contains('Delivery'));
      expect(const PaymentRulesInput(onlineEnabled: true).warnings(gatewayReady: true), isEmpty);
      expect(const PaymentRulesInput(advancePercent: '30').warnings(gatewayReady: true).length, 1);
    });

    test('fromRow and enabledTypesOf', () {
      final row = {
        'cash_types': ['dine_in', 'delivery'],
        'online_payment_enabled': true,
        'online_required_types': ['delivery'],
        'advance_percent': 25,
        'dine_in_enabled': true,
        'takeaway_enabled': false,
        'delivery_enabled': true,
      };
      final input = PaymentRulesInput.fromRow(row);
      expect(input.cashTypes, ['dine_in', 'delivery']);
      expect(input.onlineEnabled, isTrue);
      expect(input.onlineRequiredTypes, ['delivery']);
      expect(input.advancePercent, '25');
      expect(PaymentRulesInput.enabledTypesOf(row), ['dine_in', 'delivery']);
    });

    test('toUpdate writes only payment columns', () {
      final u = const PaymentRulesInput(onlineEnabled: true, advancePercent: '30').toUpdate();
      expect(u.keys.toSet(), {'cash_types', 'online_payment_enabled', 'online_required_types', 'advance_percent'});
      expect(u['advance_percent'], 30);
    });
  });

  group('DeliveryRulesInput', () {
    test('defaults are valid', () {
      expect(const DeliveryRulesInput().validate(), isEmpty);
    });

    test('limits', () {
      expect(const DeliveryRulesInput(defaultCharge: '-1').validate().containsKey('defaultCharge'), isTrue);
      expect(const DeliveryRulesInput(defaultCharge: '').validate().containsKey('defaultCharge'), isTrue);
      expect(const DeliveryRulesInput(etaMin: '4').validate().containsKey('etaMin'), isTrue);
      expect(const DeliveryRulesInput(etaMin: '601').validate().containsKey('etaMin'), isTrue);
      expect(const DeliveryRulesInput(etaMin: '5').validate(), isEmpty);
    });

    test('toUpdate cleans values and refuses unknown choices', () {
      final u = const DeliveryRulesInput(provider: 'drone', outOfZone: 'x', defaultCharge: '60.456', etaMin: '40').toUpdate();
      expect(u['delivery_provider'], 'restaurant');
      expect(u['delivery_out_of_zone'], 'block');
      expect(u['delivery_default_charge'], 60.46);
      expect(u['delivery_eta_min'], 40);
      final v = const DeliveryRulesInput(provider: 'third_party', outOfZone: 'default_charge').toUpdate();
      expect(v['delivery_provider'], 'third_party');
      expect(v['delivery_out_of_zone'], 'default_charge');
    });

    test('fromRow', () {
      final input = DeliveryRulesInput.fromRow({
        'delivery_provider': 'third_party',
        'delivery_default_charge': 80,
        'delivery_out_of_zone': 'default_charge',
        'delivery_eta_min': 50,
      });
      expect(input.provider, 'third_party');
      expect(input.defaultCharge, '80');
      expect(input.outOfZone, 'default_charge');
      expect(input.etaMin, '50');
    });
  });

  group('DeliveryZoneInput', () {
    test('needs a name in one language', () {
      expect(const DeliveryZoneInput().validate().containsKey('name'), isTrue);
      expect(const DeliveryZoneInput(nameEn: 'Gulshan').validate(), isEmpty);
      expect(const DeliveryZoneInput(nameBn: 'গুলশান').validate(), isEmpty);
    });

    test('numbers', () {
      expect(const DeliveryZoneInput(nameEn: 'A', charge: '-1').validate().containsKey('charge'), isTrue);
      expect(const DeliveryZoneInput(nameEn: 'A', minOrder: 'x').validate().containsKey('minOrder'), isTrue);
      expect(const DeliveryZoneInput(nameEn: 'A', freeOver: '0').validate().containsKey('freeOver'), isTrue);
      expect(const DeliveryZoneInput(nameEn: 'A', freeOver: '1000').validate(), isEmpty);
      expect(const DeliveryZoneInput(nameEn: 'A', eta: '3').validate().containsKey('eta'), isTrue);
      expect(const DeliveryZoneInput(nameEn: 'A', eta: '30').validate(), isEmpty);
    });

    test('toRow turns empty optional fields into null', () {
      final row = const DeliveryZoneInput(nameEn: ' Gulshan ', charge: '50', minOrder: '200')
          .toRow(branchId: 'br1', sortOrder: 20);
      expect(row['branch_id'], 'br1');
      expect(row['name_en'], 'Gulshan');
      expect(row['name_bn'], isNull);
      expect(row['charge'], 50.0);
      expect(row['min_order'], 200.0);
      expect(row['free_delivery_over'], isNull);
      expect(row['eta_min'], isNull);
      expect(row['is_active'], isTrue);
      expect(row['sort_order'], 20);
    });

    test('toRow keeps optional values', () {
      final row = const DeliveryZoneInput(nameBn: 'গুলশান', freeOver: '1500', eta: '35', isActive: false)
          .toRow(branchId: 'br1', sortOrder: 10);
      expect(row['free_delivery_over'], 1500.0);
      expect(row['eta_min'], 35);
      expect(row['is_active'], isFalse);
    });

    test('a zone row becomes a form and back', () {
      final zone = DeliveryZoneRow.fromRow({
        'id': 'z1',
        'name_en': 'Dhanmondi',
        'name_bn': 'ধানমন্ডি',
        'charge': 60,
        'min_order': 300,
        'free_delivery_over': 1500,
        'eta_min': 40,
        'is_active': false,
        'sort_order': 10,
      });
      expect(zone.displayName, 'Dhanmondi / ধানমন্ডি');
      final input = DeliveryZoneInput.fromRow(zone);
      expect(input.charge, '60');
      expect(input.freeOver, '1500');
      expect(input.eta, '40');
      expect(input.isActive, isFalse);
      expect(input.validate(), isEmpty);
    });

    test('display name with one language', () {
      expect(const DeliveryZoneRow(id: 'a', nameBn: 'বনানী').displayName, 'বনানী');
      expect(const DeliveryZoneRow(id: 'a', nameEn: 'Banani').displayName, 'Banani');
    });
  });

  group('zone order', () {
    List<DeliveryZoneRow> zones(int n) => [
          for (var i = 0; i < n; i++) DeliveryZoneRow(id: 'z$i', nameEn: 'Z$i', sortOrder: (i + 1) * 10),
        ];

    test('moving down uses the list convention', () {
      final updates = zoneOrderUpdates(zones(3), 0, 2);
      // z0 moves between z1 and z2: order becomes z1, z0, z2.
      expect(updates.map((u) => '${u.id}:${u.sortOrder}').toList(), ['z1:10', 'z0:20']);
    });

    test('moving to the end', () {
      final updates = zoneOrderUpdates(zones(3), 0, 3);
      expect(updates.map((u) => '${u.id}:${u.sortOrder}').toList(), ['z1:10', 'z2:20', 'z0:30']);
    });

    test('moving up', () {
      final updates = zoneOrderUpdates(zones(3), 2, 0);
      expect(updates.map((u) => '${u.id}:${u.sortOrder}').toList(), ['z2:10', 'z0:20', 'z1:30']);
    });

    test('dropping in place changes nothing', () {
      expect(zoneOrderUpdates(zones(3), 1, 1), isEmpty);
      expect(zoneOrderUpdates(zones(3), 1, 2), isEmpty);
    });

    test('bad indexes are ignored', () {
      expect(zoneOrderUpdates(zones(3), 5, 0), isEmpty);
      expect(zoneOrderUpdates(const [], 0, 0), isEmpty);
    });

    test('messy positions are tidied by a move', () {
      final messy = [
        const DeliveryZoneRow(id: 'a', nameEn: 'A', sortOrder: 0),
        const DeliveryZoneRow(id: 'b', nameEn: 'B', sortOrder: 0),
      ];
      final updates = zoneOrderUpdates(messy, 0, 2);
      expect(updates.map((u) => '${u.id}:${u.sortOrder}').toList(), ['b:10', 'a:20']);
    });

    test('next position goes after the last', () {
      expect(nextZoneSortOrder(const []), 10);
      expect(nextZoneSortOrder(zones(3)), 40);
    });
  });

  group('deliveryWarnings', () {
    test('no zones and blocking means nobody can order', () {
      final w = deliveryWarnings(
        deliveryEnabled: true,
        rules: const DeliveryRulesInput(),
        zones: const [],
      );
      expect(w.length, 1);
    });

    test('an inactive zone does not count', () {
      final w = deliveryWarnings(
        deliveryEnabled: true,
        rules: const DeliveryRulesInput(),
        zones: const [DeliveryZoneRow(id: 'a', nameEn: 'A', isActive: false)],
      );
      expect(w.length, 1);
    });

    test('no warning when a zone is active, other addresses are accepted, or delivery is off', () {
      expect(
        deliveryWarnings(
          deliveryEnabled: true,
          rules: const DeliveryRulesInput(),
          zones: const [DeliveryZoneRow(id: 'a', nameEn: 'A')],
        ),
        isEmpty,
      );
      expect(
        deliveryWarnings(
          deliveryEnabled: true,
          rules: const DeliveryRulesInput(outOfZone: 'default_charge'),
          zones: const [],
        ),
        isEmpty,
      );
      expect(
        deliveryWarnings(deliveryEnabled: false, rules: const DeliveryRulesInput(), zones: const []),
        isEmpty,
      );
    });
  });

  group('gateway', () {
    test('status parsing', () {
      expect(GatewayStatus.parse(null).configured, isFalse);
      expect(GatewayStatus.parse({'configured': false}).configured, isFalse);
      final s = GatewayStatus.parse({
        'configured': true,
        'mode': 'live',
        'is_active': true,
        'store_id': 'abc123live',
        'updated_at': '2026-11-20T10:00:00Z',
      });
      expect(s.configured, isTrue);
      expect(s.isLive, isTrue);
      expect(s.isActive, isTrue);
      expect(s.storeId, 'abc123live');
      expect(s.updatedAt, isNotNull);
    });

    test('the first connection needs the password, later saves do not', () {
      expect(const GatewayInput(storeId: 'abc').validate(alreadyConfigured: false).containsKey('secret'), isTrue);
      expect(const GatewayInput(storeId: 'abc').validate(alreadyConfigured: true), isEmpty);
      expect(const GatewayInput(storeId: 'abc', secret: 'pw').validate(alreadyConfigured: false), isEmpty);
      expect(const GatewayInput(secret: 'pw').validate(alreadyConfigured: true).containsKey('storeId'), isTrue);
      expect(GatewayInput(storeId: 'x' * 81, secret: 'pw').validate(alreadyConfigured: true).containsKey('storeId'), isTrue);
    });

    test('IPN address', () {
      expect(gatewayIpnUrl('https://abc.supabase.co'), 'https://abc.supabase.co/functions/v1/payments-callback?result=ipn');
      expect(gatewayIpnUrl('https://abc.supabase.co///'), 'https://abc.supabase.co/functions/v1/payments-callback?result=ipn');
      expect(gatewayIpnUrl(''), '');
    });
  });

  test('order type names', () {
    expect(orderTypeName('dine_in'), 'Dine-in');
    expect(orderTypeName('takeaway'), 'Takeaway');
    expect(orderTypeName('delivery'), 'Delivery');
  });
}
