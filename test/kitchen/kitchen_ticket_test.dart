import 'package:ez_menu/features/kitchen/kitchen_models.dart';
import 'package:ez_menu/features/kitchen/kitchen_ticket.dart';
import 'package:ez_menu/features/receipt/receipt_doc.dart';
import 'package:flutter_test/flutter_test.dart';

KitchenTicket sample({
  String type = 'dine_in',
  String? table = '4',
  bool priority = false,
  String? note,
  DateTime? scheduled,
}) =>
    KitchenTicket(
      id: 'o1',
      orderNo: 'A-101',
      orderType: type,
      status: 'confirmed',
      tableName: table,
      priority: priority,
      note: note,
      scheduledFor: scheduled,
      items: const [
        KitchenItem(
          id: 'i1',
          nameEn: 'Beef burger',
          nameBn: 'বিফ বার্গার',
          quantity: 2,
          options: [KitchenOption(group: 'Spice', name: 'Hot'), KitchenOption(name: 'Extra cheese')],
          note: 'No onion',
        ),
        KitchenItem(id: 'i2', nameBn: 'চা', isAddition: true),
      ],
    );

List<String> texts(ReceiptDoc doc) => [
      for (final b in doc.blocks)
        if (b is ReceiptText) b.text,
    ];

void main() {
  test('a dine-in ticket leads with the table and the order number', () {
    final doc = buildKitchenTicketDoc(sample());
    final t = texts(doc);
    expect(t.first, equals('Kitchen ticket'));
    expect(t, contains('Table 4'));
    expect(t, contains('Order A-101'));
    expect(doc.fileName, equals('kitchen-ticket-A-101'));
  });

  test('other order types lead with the type', () {
    expect(texts(buildKitchenTicketDoc(sample(type: 'delivery', table: null))), contains('Delivery'));
    expect(texts(buildKitchenTicketDoc(sample(type: 'takeaway', table: null))), contains('Takeaway'));
  });

  test('every dish is listed with its quantity, choices and note, and no price', () {
    final doc = buildKitchenTicketDoc(sample());
    final items = doc.blocks.whereType<ReceiptItem>().toList();
    expect(items.length, equals(2));
    expect(items[0].quantity, equals('2 x'));
    expect(items[0].name, equals('Beef burger / বিফ বার্গার'));
    expect(items[0].details, equals(['Spice: Hot', 'Extra cheese', 'Note: No onion']));
    expect(items[0].amount, isEmpty);
    expect(items[1].name, equals('চা (added)'));
    expect(items[1].details, isEmpty);
  });

  test('priority, scheduled time, notes and station are printed when present', () {
    final doc = buildKitchenTicketDoc(
      sample(priority: true, note: 'Allergy: nuts', scheduled: DateTime(2026, 11, 29, 19, 30)),
      branchName: 'Gulshan',
      stationName: 'Grill',
    );
    final t = texts(doc);
    expect(t, contains('Priority'));
    expect(t, contains('For Sun 7:30 pm'));
    expect(t, contains('Order note: Allergy: nuts'));
    expect(t, contains('Gulshan - Station: Grill'));
  });

  test('the print time is shown only when given', () {
    expect(texts(buildKitchenTicketDoc(sample())).any((s) => s.startsWith('Printed')), isFalse);
    final doc = buildKitchenTicketDoc(sample(), printedAt: DateTime(2026, 11, 29, 8, 5));
    expect(texts(doc), contains('Printed 8:05 am'));
  });

  test('plain text keeps the dishes readable', () {
    final text = buildKitchenTicketDoc(sample()).toPlainText();
    expect(text, contains('2 x Beef burger / বিফ বার্গার'));
    expect(text, contains('Spice: Hot'));
  });
}
