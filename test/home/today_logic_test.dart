import 'package:ez_menu/features/home/today_logic.dart';
import 'package:ez_menu/features/orders/order_permissions.dart';
import 'package:ez_menu/features/orders/order_stats.dart';
import 'package:ez_menu/features/orders/order_summary.dart';
import 'package:flutter_test/flutter_test.dart';

OrderSummary order(String id, {String status = 'new', String pay = 'unpaid', double paid = 0, double total = 500}) =>
    OrderSummary(
      id: id,
      orderNo: '1',
      orderType: 'takeaway',
      status: status,
      paymentStatus: pay,
      amountPaid: paid,
      total: total,
    );

void main() {
  group('liveTiles', () {
    test('adds up kitchen and ready groups', () {
      final stats = OrderStats(
        live: const LiveCounts(fresh: 2, confirmed: 1, preparing: 3, ready: 1, outForDelivery: 2, served: 4),
        unpaid: 5,
      );
      final tiles = {for (final t in liveTiles(stats)) t.key: t.count};
      expect(tiles, {'new': 2, 'kitchen': 4, 'ready': 3, 'unpaid': 5});
    });

    test('is all zero for an empty day', () {
      expect(liveTiles(OrderStats.empty).every((t) => t.count == 0), isTrue);
    });

    test('keeps a fixed order', () {
      expect(liveTiles(OrderStats.empty).map((t) => t.key).toList(), ['new', 'kitchen', 'ready', 'unpaid']);
    });
  });

  group('waitingText', () {
    test('says nothing for none', () => expect(waitingText(0), ''));
    test('singular', () => expect(waitingText(1), '1 new order has been waiting too long'));
    test('plural', () => expect(waitingText(3), '3 new orders have been waiting too long'));
  });

  group('typeShares', () {
    test('skips types with no orders and sums to one', () {
      final shares = typeShares(const OrdersByType(dineIn: 6, takeaway: 0, delivery: 2));
      expect(shares.map((s) => s.type).toList(), ['dine_in', 'delivery']);
      expect(shares.map((s) => s.count).toList(), [6, 2]);
      expect(shares.fold<double>(0, (a, s) => a + s.fraction), closeTo(1, 1e-9));
      expect(shares.first.fraction, closeTo(0.75, 1e-9));
      expect(shares.first.label, 'Dine-in');
    });

    test('is empty for no orders', () {
      expect(typeShares(const OrdersByType()), isEmpty);
    });
  });

  group('collectedMethodName', () {
    test('names the methods', () {
      expect(collectedMethodName('cash'), 'Cash');
      expect(collectedMethodName('mfs'), 'Mobile banking');
      expect(collectedMethodName('online'), 'Online');
    });
  });

  group('topSellers', () {
    test('limits and drops empty rows', () {
      final stats = OrderStats(bestSellers: [
        for (var i = 1; i <= 7; i++) BestSeller(nameEn: 'Dish $i', quantity: 10 - i),
        const BestSeller(nameEn: '', quantity: 3),
        const BestSeller(nameEn: 'Sold none', quantity: 0),
      ]);
      final top = topSellers(stats);
      expect(top.length, 5);
      expect(top.first.name, 'Dish 1');
      expect(topSellers(stats, limit: 2).length, 2);
    });
  });

  group('boardSignature', () {
    test('is the same for the same orders', () {
      expect(boardSignature([order('a'), order('b')]), boardSignature([order('a'), order('b')]));
    });

    test('changes when a status changes', () {
      expect(boardSignature([order('a')]), isNot(boardSignature([order('a', status: 'preparing')])));
    });

    test('changes when a payment is taken', () {
      expect(
        boardSignature([order('a')]),
        isNot(boardSignature([order('a', pay: 'paid', paid: 500)])),
      );
    });

    test('changes when an order leaves the board or a new one arrives', () {
      expect(boardSignature([order('a'), order('b')]), isNot(boardSignature([order('a')])));
      expect(boardSignature([order('a')]), isNot(boardSignature([order('a'), order('c')])));
    });

    test('changes when the total is edited', () {
      expect(boardSignature([order('a')]), isNot(boardSignature([order('a', total: 450)])));
    });

    test('is stable for an empty board', () {
      expect(boardSignature(const []), boardSignature(const []));
    });
  });

  group('ordersTodayText', () {
    test('none', () => expect(ordersTodayText(0), 'No orders yet today'));
    test('one', () => expect(ordersTodayText(1), '1 order so far today'));
    test('many', () => expect(ordersTodayText(12), '12 orders so far today'));
  });

  group('canSeeSales', () {
    test('is for people who take payments', () {
      for (final role in [MemberRole.owner, MemberRole.admin, MemberRole.manager, MemberRole.cashier]) {
        expect(OrderPermissions(role).canSeeSales, isTrue, reason: role);
      }
      for (final role in [MemberRole.waiter, MemberRole.kitchen]) {
        expect(OrderPermissions(role).canSeeSales, isFalse, reason: role);
      }
      expect(OrderPermissions.none.canSeeSales, isFalse);
    });
  });
}
