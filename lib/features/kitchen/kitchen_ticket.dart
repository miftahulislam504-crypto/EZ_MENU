import '../ordering/order_labels.dart';
import '../receipt/receipt_doc.dart';
import 'kitchen_logic.dart';
import 'kitchen_models.dart';

/// The paper ticket for the kitchen printer, as a [ReceiptDoc] so it is drawn
/// and printed by the same code as the customer receipt (which is what makes
/// Bangla dish names print correctly).
///
/// It carries no prices. [stationName] is printed when the ticket is for one
/// station only; [printedAt] is the time shown at the bottom.
ReceiptDoc buildKitchenTicketDoc(
  KitchenTicket ticket, {
  String? branchName,
  String? stationName,
  DateTime? printedAt,
}) {
  final blocks = <ReceiptBlock>[];

  blocks.add(const ReceiptText('Kitchen ticket', size: ReceiptSize.small, muted: true));
  final heading = ticket.orderType == 'dine_in' && ticket.tableName != null
      ? 'Table ${ticket.tableName}'
      : orderTypeLabel(ticket.orderType, bangla: false);
  blocks.add(ReceiptText(heading, size: ReceiptSize.title, bold: true));
  blocks.add(ReceiptText('Order ${ticket.orderNo}', size: ReceiptSize.large, bold: true));
  if (ticket.priority) {
    blocks.add(const ReceiptText('Priority', size: ReceiptSize.large, bold: true));
  }
  if (ticket.isScheduled) {
    blocks.add(ReceiptText('For ${scheduledText(ticket.scheduledFor!)}', bold: true));
  }
  final where = [
    if (branchName != null && branchName.trim().isNotEmpty) branchName.trim(),
    if (stationName != null && stationName.trim().isNotEmpty) 'Station: ${stationName.trim()}',
  ].join(' - ');
  if (where.isNotEmpty) blocks.add(ReceiptText(where, size: ReceiptSize.small, muted: true));

  blocks.add(const ReceiptDivider());
  if (ticket.note != null) {
    blocks.add(ReceiptText('Order note: ${ticket.note}', align: ReceiptAlign.left, bold: true));
    blocks.add(const ReceiptDivider());
  }

  for (final item in ticket.items) {
    final names = <String>[
      if (item.nameEn != null) item.nameEn!,
      if (item.nameBn != null && item.nameBn != item.nameEn) item.nameBn!,
    ];
    final name = names.isEmpty ? item.name : names.join(' / ');
    blocks.add(ReceiptItem(
      quantity: '${item.quantity} x',
      name: item.isAddition ? '$name (added)' : name,
      amount: '',
      details: [
        for (final option in item.options) option.text,
        if (item.note != null) 'Note: ${item.note}',
      ],
    ));
  }

  blocks.add(const ReceiptDivider());
  final at = printedAt;
  if (at != null) {
    final local = at.toLocal();
    final h12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final mm = local.minute.toString().padLeft(2, '0');
    blocks.add(ReceiptText(
      'Printed $h12:$mm ${local.hour < 12 ? 'am' : 'pm'}',
      size: ReceiptSize.small,
      muted: true,
    ));
  }
  blocks.add(const ReceiptGap(2));

  return ReceiptDoc(
    blocks: blocks,
    kind: ReceiptKind.receipt,
    fileName: 'kitchen-ticket-${ticket.orderNo}',
    bangla: false,
  );
}
