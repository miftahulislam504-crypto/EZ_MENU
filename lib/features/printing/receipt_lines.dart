import '../receipt/receipt_doc.dart';
import 'ticket_layout.dart';

/// Moves between the two ways the app describes a printed page: a
/// [ReceiptDoc] (the receipt screen and its picture renderer) and a list of
/// [TicketLine]s (what the printers use). Pure Dart.

/// A receipt as ticket lines, so a receipt job for a printer in text mode can
/// be laid out in characters.
List<TicketLine> receiptDocLines(ReceiptDoc doc) {
  final lines = <TicketLine>[];
  for (final block in doc.blocks) {
    switch (block) {
      case ReceiptText():
        lines.add(TicketLine(
          block.text,
          align: _align(block.align),
          bold: block.bold,
          large: block.size == ReceiptSize.title || block.size == ReceiptSize.large,
          muted: block.muted,
        ));
      case ReceiptRow():
        lines.add(TicketLine.row(block.left, block.right, bold: block.bold, muted: block.muted));
      case ReceiptItem():
        lines.add(TicketLine.item(
          quantity: block.quantity,
          name: block.name,
          right: block.amount,
          details: block.details,
          bold: false,
        ));
      case ReceiptDivider():
        lines.add(TicketLine.divider(solid: !block.dashed));
      case ReceiptGap():
        lines.add(TicketLine.gap(block.units));
    }
  }
  return lines;
}

TicketAlign _align(ReceiptAlign align) {
  switch (align) {
    case ReceiptAlign.left:
      return TicketAlign.left;
    case ReceiptAlign.center:
      return TicketAlign.center;
    case ReceiptAlign.right:
      return TicketAlign.right;
  }
}

/// Ticket lines as a [ReceiptDoc], which the existing receipt renderer draws
/// as a picture with the Bangla-capable font.
ReceiptDoc ticketLinesToDoc(List<TicketLine> lines, {String fileName = 'ticket'}) {
  final blocks = <ReceiptBlock>[];
  for (final line in lines) {
    switch (line.kind) {
      case TicketLineKind.text:
        blocks.add(ReceiptText(
          line.text,
          align: _receiptAlign(line.align),
          size: line.large
              ? ReceiptSize.title
              : (line.muted && !line.bold ? ReceiptSize.small : ReceiptSize.normal),
          bold: line.bold,
          muted: line.muted,
        ));
      case TicketLineKind.row:
        blocks.add(ReceiptRow(line.text, line.right, bold: line.bold, muted: line.muted));
      case TicketLineKind.item:
        blocks.add(ReceiptItem(
          quantity: line.quantity,
          name: line.text,
          amount: line.right,
          details: line.details,
        ));
      case TicketLineKind.divider:
        blocks.add(ReceiptDivider(dashed: !line.solid));
      case TicketLineKind.gap:
        blocks.add(ReceiptGap(line.units));
    }
  }
  return ReceiptDoc(blocks: blocks, kind: ReceiptKind.receipt, fileName: fileName, bangla: true);
}

ReceiptAlign _receiptAlign(TicketAlign align) {
  switch (align) {
    case TicketAlign.left:
      return ReceiptAlign.left;
    case TicketAlign.center:
      return ReceiptAlign.center;
    case TicketAlign.right:
      return ReceiptAlign.right;
  }
}
