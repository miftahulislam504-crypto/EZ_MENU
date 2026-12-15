import 'package:ez_menu/features/kitchen_routing/routing_logic.dart';
import 'package:ez_menu/features/kitchen_routing/routing_models.dart';
import 'package:flutter_test/flutter_test.dart';

RouteRule rule(
  String kind, {
  String? id = 'r',
  String station = 's1',
  String stationName = 'Grill',
  String? item,
  String? category,
  String? orderType,
  bool active = true,
  bool stationActive = true,
  String source = 'route',
}) =>
    RouteRule(
      id: id,
      source: source,
      stationId: station,
      stationNameEn: stationName,
      stationActive: stationActive,
      itemId: item == null ? null : 'i-$item',
      itemNameEn: item,
      categoryId: category == null ? null : 'c-$category',
      categoryNameEn: category,
      orderType: orderType,
      isActive: active,
      kind: kind,
    );

StationRoutingView view({
  List<RouteRule> rules = const [],
  String? defaultStation,
  List<RoutingStation>? stations,
}) =>
    StationRoutingView(
      branchId: 'b1',
      canManage: true,
      defaultStationId: defaultStation,
      stations: stations ??
          const [
            RoutingStation(id: 's1', nameEn: 'Grill'),
            RoutingStation(id: 's2', nameEn: 'Bar'),
            RoutingStation(id: 's3', nameEn: 'Packing', isActive: false),
          ],
      rules: rules,
      categories: const [
        RoutingCategory(id: 'c-Food', nameEn: 'Food'),
        RoutingCategory(id: 'c-Burgers', parentId: 'c-Food', nameEn: 'Burgers'),
        RoutingCategory(id: 'c-Drinks', nameEn: 'Drinks'),
      ],
      items: const [
        RoutingItem(id: 'i-Beef burger', categoryId: 'c-Burgers', nameEn: 'Beef burger'),
        RoutingItem(id: 'i-Cola', categoryId: 'c-Drinks', nameEn: 'Cola'),
        RoutingItem(id: 'i-Tea', categoryId: 'c-Drinks', nameEn: 'Tea', nameBn: 'চা'),
      ],
    );

RoutePreview preview(String kind, {String? station = 'Grill', String? orderType, String source = 'route', String? matched}) => RoutePreview(
      item: const RoutePreviewItem(
        id: 'i1',
        nameEn: 'Beef burger',
        categoryId: 'c1',
        categoryNameEn: 'Burgers',
        parentId: 'c0',
        parentNameEn: 'Food',
      ),
      orderType: orderType,
      station: station == null ? null : RoutingStation(id: 's1', nameEn: station),
      kind: kind,
      source: source,
      matchedCategoryId: matched == null ? null : 'c1',
      matchedCategoryNameEn: matched,
    );

void main() {
  group('rule wording', () {
    test('a dish rule', () {
      expect(ruleSentence(rule('dish', item: 'Beef burger')), 'Dish Beef burger goes to Grill');
      expect(
        ruleSentence(rule('dish_order_type', item: 'Beef burger', orderType: 'delivery')),
        'Dish Beef burger goes to Grill for delivery orders',
      );
    });

    test('a category rule', () {
      expect(ruleSentence(rule('category', category: 'Drinks', stationName: 'Bar')), 'Category Drinks goes to Bar');
      expect(
        ruleSentence(rule('category_order_type', category: 'Drinks', stationName: 'Bar', orderType: 'dine_in')),
        'Category Drinks goes to Bar for dine-in orders',
      );
    });

    test('an order type rule reads as a heading and a colon', () {
      expect(ruleSentence(rule('catch_all', orderType: 'delivery', stationName: 'Packing')), 'Delivery orders: Packing');
      expect(ruleSentence(rule('catch_all', orderType: 'takeaway', stationName: 'Packing')), 'Takeaway orders: Packing');
    });

    test('explanations name the station and the order type', () {
      expect(ruleExplanation(rule('dish', item: 'x')), 'Every order of this dish is made at Grill.');
      expect(ruleExplanation(rule('dish_order_type', item: 'x', orderType: 'takeaway')), contains('takeaway orders'));
      expect(ruleExplanation(rule('catch_all', orderType: 'delivery')), contains('delivery orders that match no other rule'));
      expect(ruleExplanation(rule('category', category: 'x', source: 'category_setup', id: null)), contains('kitchen station setup'));
    });

    test('warnings for a station or a rule that is turned off', () {
      expect(ruleWarning(rule('dish', item: 'x')), isNull);
      expect(ruleWarning(rule('dish', item: 'x', stationActive: false)), contains('station is turned off'));
      expect(ruleWarning(rule('dish', item: 'x', active: false)), 'This rule is turned off.');
    });

    test('kind labels and ranks follow the order of checking', () {
      for (var i = 0; i < routeKinds.length - 1; i++) {
        expect(routeKindRank(routeKinds[i]), lessThan(routeKindRank(routeKinds[i + 1]) + 1));
      }
      expect(routeKindRank('dish_order_type'), 1);
      expect(routeKindRank('catch_all'), 7);
      expect(routeKindRank('unknown'), 9);
      for (final kind in routeKinds) {
        expect(routeKindLabel(kind).isNotEmpty, isTrue);
      }
    });

    test('order type labels', () {
      expect(routeOrderTypeLabel('dine_in'), 'Dine-in');
      expect(routeOrderTypeLabel(null), 'Every order type');
    });
  });

  group('precedence explanation', () {
    test('lists eight steps from the dish to no station', () {
      expect(routePrecedence.length, 8);
      expect(routePrecedence.first.title, 'Dish and order type');
      expect(routePrecedence.last.title, 'No station');
      expect([for (final s in routePrecedence) s.rank], [1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test('has no emoji, arrow, middle dot or exclamation mark', () {
      final texts = [routePrecedenceIntro, applyToOpenOrdersBody, for (final s in routePrecedence) ...[s.title, s.detail]];
      for (final text in texts) {
        expect(text.contains('!'), isFalse);
        expect(text.contains('\u00B7'), isFalse);
        expect(text.runes.every((r) => r < 0x2190 || r > 0x2BFF), isTrue);
        expect(text.runes.every((r) => r < 0x1F000), isTrue);
      }
    });

    test('default station text covers none, off and on', () {
      expect(defaultStationText(view()), contains('No default station'));
      expect(defaultStationText(view(defaultStation: 's1')), 'Dishes that match no rule go to Grill.');
      expect(defaultStationText(view(defaultStation: 's3')), contains('turned off'));
    });
  });

  group('preview wording', () {
    test('headline', () {
      expect(previewHeadline(preview('dish')), 'Beef burger goes to Grill');
      expect(previewHeadline(preview('none', station: null)), 'Beef burger has no station');
    });

    test('reason for each kind', () {
      expect(previewReason(preview('dish_order_type', orderType: 'delivery')), 'A rule for this dish and delivery orders applies.');
      expect(previewReason(preview('dish')), 'A rule for this dish applies.');
      expect(previewReason(preview('category_order_type', orderType: 'dine_in', matched: 'Burgers')), 'A rule for the category Burgers and dine-in orders applies.');
      expect(previewReason(preview('category', matched: 'Burgers')), 'A rule for the category Burgers applies.');
      expect(
        previewReason(preview('category', matched: 'Burgers', source: 'category_setup')),
        'The category Burgers is set to this station in the kitchen station setup.',
      );
      expect(previewReason(preview('parent', matched: 'Food')), 'A rule for the parent category Food applies.');
      expect(previewReason(preview('parent_order_type', orderType: 'takeaway', matched: 'Food')), contains('parent category Food and takeaway orders'));
      expect(previewReason(preview('catch_all', orderType: 'delivery')), contains('the rule for delivery orders applies'));
      expect(previewReason(preview('default')), contains('default station'));
      expect(previewReason(preview('none', station: null)), 'No rule matched and the branch has no default station.');
    });

    test('error codes', () {
      expect(routingErrorText('not_allowed'), contains('do not have access'));
      expect(routingErrorText('item_not_found'), contains('not found'));
      expect(routingErrorText('invalid_order_type'), contains('dine-in'));
      expect(routingErrorText('something'), contains('could not be loaded'));
    });
  });

  group('grouping', () {
    final rules = [
      rule('catch_all', id: '1', orderType: 'delivery', station: 's2', stationName: 'Bar'),
      rule('dish', id: '2', item: 'Cola', station: 's2', stationName: 'Bar'),
      rule('category', id: '3', category: 'Burgers'),
      rule('dish_order_type', id: '4', item: 'Beef burger', orderType: 'delivery'),
      rule('dish', id: '5', item: 'Beef burger'),
      rule('category', id: null, source: 'category_setup', category: 'Drinks', station: 's2', stationName: 'Bar'),
    ];

    test('one group per station in the order of the stations', () {
      final groups = groupRulesByStation(view(rules: rules, defaultStation: 's1'));
      expect(groups.map((g) => g.station.id).toList(), ['s1', 's2', 's3']);
      expect(groups[0].isDefault, isTrue);
      expect(groups[1].isDefault, isFalse);
      expect(groups[0].ruleCount, 3);
      expect(groups[1].ruleCount, 3);
      expect(groups[2].rules, isEmpty);
    });

    test('rules in a group go from the most specific kind to the least, then by name', () {
      final groups = groupRulesByStation(view(rules: rules));
      expect(groups[0].rules.map((r) => r.id).toList(), ['4', '5', '3']);
      expect(groups[1].rules.map((r) => r.kind).toList(), ['dish', 'category', 'catch_all']);
    });

    test('a rule of a station the list does not have still shows', () {
      final groups = groupRulesByStation(view(rules: [rule('dish', item: 'Tea', station: 'gone', stationName: 'Old oven')]));
      expect(groups.length, 4);
      expect(groups.last.station.name, 'Old oven');
      expect(groups.last.ruleCount, 1);
    });

    test('sortRules does not change its input', () {
      final input = [rule('catch_all', orderType: 'delivery'), rule('dish', item: 'a')];
      final sorted = sortRules(input);
      expect(sorted.first.kind, 'dish');
      expect(input.first.kind, 'catch_all');
    });

    test('rule count text', () {
      expect(ruleCountText(0), 'No rules yet');
      expect(ruleCountText(1), '1 rule');
      expect(ruleCountText(4), '4 rules');
    });
  });

  group('pickers', () {
    test('category path shows the parent', () {
      final v = view();
      expect(categoryPathLabel('c-Burgers', v.categories), 'Food / Burgers');
      expect(categoryPathLabel('c-Drinks', v.categories), 'Drinks');
      expect(categoryPathLabel(null, v.categories), '');
      expect(categoryPathLabel('zzz', v.categories), '');
    });

    test('a loop in the category tree does not hang', () {
      const loop = [
        RoutingCategory(id: 'a', parentId: 'b', nameEn: 'A'),
        RoutingCategory(id: 'b', parentId: 'a', nameEn: 'B'),
      ];
      expect(categoryPathLabel('a', loop).split(' / ').length, lessThan(8));
    });

    test('dish search matches English and Bangla names without case', () {
      final items = view().items;
      expect(filterRoutingItems(items, 'bur').map((i) => i.id).toList(), ['i-Beef burger']);
      expect(filterRoutingItems(items, 'CO').map((i) => i.id).toList(), ['i-Cola']);
      expect(filterRoutingItems(items, 'চা').map((i) => i.id).toList(), ['i-Tea']);
      expect(filterRoutingItems(items, '').length, 3);
      expect(filterRoutingItems(items, '', limit: 2).length, 2);
      expect(filterRoutingItems(items, 'zzz'), isEmpty);
    });
  });

  group('validation before save', () {
    final v = view(rules: [
      rule('dish', id: 'r9', item: 'Beef burger', station: 's2', stationName: 'Bar'),
      rule('category', id: null, source: 'category_setup', category: 'Drinks', station: 's2', stationName: 'Bar'),
    ]);

    test('a dish rule needs a station and a dish', () {
      expect(const RouteDraft(stationId: 's1', itemId: 'i-Cola').validate(v), isEmpty);
      expect(const RouteDraft().validate(v).keys.toList()..sort(), ['item', 'station']);
      expect(const RouteDraft(stationId: 's1', itemId: 'unknown').validate(v).keys, ['item']);
    });

    test('a category rule needs a category', () {
      const draft = RouteDraft(stationId: 's1', target: RouteTarget.category);
      expect(draft.validate(v).keys, ['category']);
      expect(draft.copyWith(categoryId: 'c-Drinks').validate(v), isEmpty);
      expect(draft.copyWith(categoryId: 'c-Drinks', orderType: 'delivery').validate(v), isEmpty);
    });

    test('an order type rule needs an order type', () {
      const draft = RouteDraft(stationId: 's1', target: RouteTarget.orderType);
      expect(draft.validate(v)['order_type'], contains('default station'));
      expect(draft.copyWith(orderType: 'delivery').validate(v), isEmpty);
      expect(draft.copyWith(orderType: 'drive_thru').validate(v)['order_type'], contains('dine-in'));
    });

    test('a station that is turned off or unknown is refused', () {
      expect(const RouteDraft(stationId: 's3', itemId: 'i-Cola').validate(v)['station'], contains('turned off'));
      expect(const RouteDraft(stationId: 'zzz', itemId: 'i-Cola').validate(v)['station'], contains('does not belong'));
    });

    test('saving over another rule with the same target is announced', () {
      const draft = RouteDraft(stationId: 's1', itemId: 'i-Beef burger');
      expect(draft.sameTarget(v.rules)!.id, 'r9');
      expect(draft.replaceNotice(v), 'A rule for this already sends it to Bar. Saving replaces that rule.');
      expect(const RouteDraft(stationId: 's1', itemId: 'i-Cola').replaceNotice(v), isNull);
    });

    test('editing a rule does not count the rule itself', () {
      final edit = RouteDraft.from(v.rules.first);
      expect(edit.isNew, isFalse);
      expect(edit.sameTarget(v.rules), isNull);
      expect(edit.target, RouteTarget.dish);
    });

    test('a category rule for every order type replaces the setup of that category', () {
      const draft = RouteDraft(stationId: 's1', target: RouteTarget.category, categoryId: 'c-Drinks');
      expect(draft.setupNotice(v), contains('kitchen station setup'));
      expect(draft.copyWith(orderType: 'delivery').setupNotice(v), isNull);
      expect(const RouteDraft(stationId: 's1', itemId: 'i-Cola').setupNotice(v), isNull);
    });

    test('the target clears what does not belong to it in the save call', () {
      const draft = RouteDraft(stationId: 's1', target: RouteTarget.dish, itemId: 'i-Cola', categoryId: 'c-Drinks', orderType: 'delivery');
      final params = draft.rpcParams('b1');
      expect(params, {
        'p_branch_id': 'b1',
        'p_station_id': 's1',
        'p_item_id': 'i-Cola',
        'p_category_id': null,
        'p_order_type': 'delivery',
        'p_is_active': true,
        'p_route_id': null,
      });
      final catchAll = const RouteDraft(stationId: 's1', target: RouteTarget.orderType, itemId: 'x', categoryId: 'y', orderType: 'takeaway').rpcParams('b1');
      expect(catchAll['p_item_id'], isNull);
      expect(catchAll['p_category_id'], isNull);
    });

    test('from() takes the target of an existing rule', () {
      expect(RouteDraft.from(rule('category', category: 'Drinks')).target, RouteTarget.category);
      expect(RouteDraft.from(rule('catch_all', orderType: 'delivery')).target, RouteTarget.orderType);
      expect(RouteDraft.from(rule('dish', item: 'x', active: false)).isActive, isFalse);
    });

    test('copyWith can clear the order type', () {
      const draft = RouteDraft(orderType: 'delivery');
      expect(draft.copyWith(clearOrderType: true).orderType, isNull);
      expect(draft.copyWith().orderType, 'delivery');
    });

    test('the sentence shown in the form follows the choices', () {
      expect(draftSentence(const RouteDraft(stationId: 's1', itemId: 'i-Cola'), v), 'Dish Cola goes to Grill');
      expect(draftSentence(const RouteDraft(stationId: 's2'), v), 'Dish chosen below goes to Bar');
      expect(
        draftSentence(const RouteDraft(stationId: 's1', target: RouteTarget.category, categoryId: 'c-Burgers', orderType: 'delivery'), v),
        'Category Food / Burgers goes to Grill for delivery orders',
      );
      expect(draftSentence(const RouteDraft(stationId: 's1', target: RouteTarget.orderType, orderType: 'delivery'), v), 'Delivery orders: Grill');
    });
  });

  group('apply to open orders', () {
    test('result wording', () {
      expect(rerouteResultText(const RerouteResult()), 'There are no waiting lines in open orders.');
      expect(rerouteResultText(const RerouteResult(checked: 1)), 'The waiting line is already at the right station.');
      expect(rerouteResultText(const RerouteResult(checked: 5)), 'All 5 waiting lines are already at the right station.');
      expect(rerouteResultText(const RerouteResult(changed: 1, checked: 4)), 'Moved 1 waiting line to the station the rules give. 4 checked.');
      expect(rerouteResultText(const RerouteResult(changed: 3, checked: 12)), 'Moved 3 waiting lines to the station the rules give. 12 checked.');
    });

    test('the confirm text says what stays', () {
      expect(applyToOpenOrdersTitle, 'Apply to open orders');
      expect(applyToOpenOrdersBody, contains('already being cooked stay'));
    });
  });
}
