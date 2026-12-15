import '../receipt/receipt_pdf.dart';
import '../receipt/receipt_render.dart';
import 'kitchen_models.dart';
import 'kitchen_ticket.dart';

/// Opens the print dialog with the kitchen ticket of [ticket] on an 80 mm roll.
/// Throws when the ticket cannot be drawn or printed.
Future<void> printKitchenTicket(
  KitchenTicket ticket, {
  String? branchName,
  String? stationName,
}) async {
  final doc = buildKitchenTicketDoc(
    ticket,
    branchName: branchName,
    stationName: stationName,
    printedAt: DateTime.now(),
  );
  const paper = ReceiptPaper.roll80;
  final rendered = await renderReceipt(doc, paper: paper);
  final pdf = await buildReceiptPdf(rendered, paper: paper, title: 'Kitchen ticket ${ticket.orderNo}');
  await printReceiptPdf(
    pdf,
    receipt: rendered,
    paper: paper,
    name: 'Kitchen ticket ${ticket.orderNo}',
  );
}
