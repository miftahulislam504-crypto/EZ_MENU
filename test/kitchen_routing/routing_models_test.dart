import 'package:ez_menu/features/kitchen_routing/routing_models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> routingJson() => {
      'branch_id': 'b1',
      'default_station_id': 's3',
      'can_manage': true,
      'stations': [
        {'id': 's1', 'name_en': 'Grill', 'name_bn': null, 'color': '#E5533D', 'sort_order': 1, 'is_active': true},
        {'id': 's2', 'name_en': 'Bar', 'name_bn': null, 'color': null, 'sort_order': 2, 'is_active': false},
        {'id': 's3', 'name_en': null, 'name_bn': 'প্যাকিং', 'color': null, 'sort_order': 3, 'is_active': true},
        {'name_en': 'no id'},
      ],
      'rules': [
        {
          'id': 'r1',
          'source': 'route',
          'station_id': 's1',
          'station_name_en': 'Grill',
          'station_active': true,
          'item_id': 'i1',
          'item_name_en': 'Beef burger',
          'category_id': null,
          'order_type': 'delivery',
          'is_active': true,
          'kind': 'dish_order_type',
        },
        {
          'id': null,
          'source': 'category_setup',
          'station_id': 's2',
          'station_name_en': 'Bar',
          'station_active': false,
          'item_id': null,
          'category_id': 'c1',
          'category_name_en': 'Drinks',
          'order_type': null,
          'is_active': true,
          'kind': 'category',
        },
        {'station_id': 's1'},
      ],
      'categories': [
        {'id': 'c0', 'parent_id': null, 'name_en': 'Food'},
        {'id': 'c1', 'parent_id': 'c0', 'name_en': 'Drinks'},
      ],
      'items': [
        {'id': 'i1', 'category_id': 'c1', 'name_en': 'Beef burger'},
        {'id': 'i2', 'category_id': 'c1', 'name_bn': 'চা'},
      ],
    };

void main() {
  group('StationRoutingView', () {
    test('reads the stations, rules, categories and dishes', () {
      final view = StationRoutingView.tryParse(routingJson())!;
      expect(view.branchId, 'b1');
      expect(view.canManage, isTrue);
      expect(view.defaultStationId, 's3');
      expect(view.stations.length, 3);
      expect(view.rules.length, 2);
      expect(view.categories.length, 2);
      expect(view.items.length, 2);
    });

    test('rows without an id or a kind are dropped', () {
      final view = StationRoutingView.tryParse(routingJson())!;
      expect(view.stations.any((s) => s.nameEn == 'no id'), isFalse);
      expect(view.rules.every((r) => r.kind.isNotEmpty), isTrue);
    });

    test('names fall back from English to Bangla', () {
      final view = StationRoutingView.tryParse(routingJson())!;
      expect(view.stationById('s3')!.name, 'প্যাকিং');
      expect(view.items.last.name, 'চা');
      expect(view.defaultStation!.id, 's3');
      expect(view.stationById('nope'), isNull);
      expect(view.stationById(null), isNull);
    });

    test('only active stations are offered and only route rules are editable', () {
      final view = StationRoutingView.tryParse(routingJson())!;
      expect(view.activeStations.map((s) => s.id).toList(), ['s1', 's3']);
      expect(view.editableRules.map((r) => r.id).toList(), ['r1']);
      expect(view.rules.last.fromCategorySetup, isTrue);
      expect(view.rules.last.isEditable, isFalse);
    });

    test('an error answer or a wrong type gives null', () {
      expect(StationRoutingView.tryParse({'error': 'not_allowed'}), isNull);
      expect(StationRoutingView.tryParse(null), isNull);
      expect(StationRoutingView.tryParse('x'), isNull);
      final empty = StationRoutingView.tryParse(<String, dynamic>{})!;
      expect(empty.stations, isEmpty);
      expect(empty.canManage, isFalse);
    });

    test('routingErrorCode', () {
      expect(routingErrorCode({'error': 'not_allowed'}), 'not_allowed');
      expect(routingErrorCode({'ok': true}), isNull);
      expect(routingErrorCode(null), isNull);
      expect(routingErrorCode({'error': ''}), isNull);
    });
  });

  group('RouteRule', () {
    test('carries the names of the dish, category and station', () {
      final rule = StationRoutingView.tryParse(routingJson())!.rules.first;
      expect(rule.kind, 'dish_order_type');
      expect(rule.itemName, 'Beef burger');
      expect(rule.stationName, 'Grill');
      expect(rule.orderType, 'delivery');
      expect(rule.isEditable, isTrue);
      expect(rule.categoryName, 'Category');
    });
  });

  group('RoutePreview', () {
    Map<String, dynamic> previewJson({Map<String, dynamic> extra = const {}}) => {
          'item': {
            'id': 'i1',
            'name_en': 'Beef burger',
            'category_id': 'c1',
            'category_name_en': 'Drinks',
            'parent_id': 'c0',
            'parent_name_en': 'Food',
          },
          'order_type': 'delivery',
          'station': {'id': 's1', 'name_en': 'Grill', 'color': '#E5533D'},
          'kind': 'parent',
          'source': 'category_setup',
          'route_id': null,
          'matched_category_id': 'c0',
          'matched_category_name_en': 'Food',
          ...extra,
        };

    test('reads where a dish goes and why', () {
      final preview = RoutePreview.tryParse(previewJson())!;
      expect(preview.item.name, 'Beef burger');
      expect(preview.item.categoryName, 'Drinks');
      expect(preview.item.parentName, 'Food');
      expect(preview.station!.name, 'Grill');
      expect(preview.kind, 'parent');
      expect(preview.source, 'category_setup');
      expect(preview.matchedCategoryName, 'Food');
      expect(preview.orderType, 'delivery');
      expect(preview.hasStation, isTrue);
    });

    test('no station gives a preview without one', () {
      final preview = RoutePreview.tryParse(previewJson(extra: {'station': null, 'kind': 'none', 'source': 'none', 'matched_category_id': null}))!;
      expect(preview.hasStation, isFalse);
      expect(preview.matchedCategoryName, isNull);
    });

    test('errors and broken answers give null', () {
      expect(RoutePreview.tryParse({'error': 'item_not_found'}), isNull);
      expect(RoutePreview.tryParse({'kind': 'dish'}), isNull);
      expect(RoutePreview.tryParse(null), isNull);
    });
  });

  group('RerouteResult', () {
    test('reads the counts', () {
      final r = RerouteResult.tryParse({'changed': 3, 'checked': 12})!;
      expect(r.changed, 3);
      expect(r.checked, 12);
      expect(RerouteResult.tryParse({'changed': '2', 'checked': 5})!.changed, 2);
      expect(RerouteResult.tryParse({'error': 'x'}), isNull);
      expect(RerouteResult.tryParse(<String, dynamic>{})!.checked, 0);
    });
  });

  test('routeKinds lists every kind the database can answer', () {
    expect(routeKinds.length, 9);
    expect(routeKinds.first, 'dish_order_type');
    expect(routeKinds.last, 'none');
  });
}
