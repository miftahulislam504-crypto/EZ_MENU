import '../../core/logic/money.dart';
import '../ordering/growth_logic.dart';
import '../ordering/order_labels.dart';
import '../ordering/order_models.dart';

/// A receipt as a list of drawing instructions. Nothing here knows about
/// fonts or paper: the same document is drawn on screen, put into a PDF for
/// the thermal printer or an A4 sheet, and turned into plain text for a chat.
enum ReceiptSize { small, normal, large, title }

enum ReceiptAlign { left, center, right }

sealed class ReceiptBlock {
  const ReceiptBlock();
}

class ReceiptText extends ReceiptBlock {
  const ReceiptText(
    this.text, {
    this.align = ReceiptAlign.center,
    this.size = ReceiptSize.normal,
    this.bold = false,
    this.muted = false,
  });

  final String text;
  final ReceiptAlign align;
  final ReceiptSize size;
  final bool bold;
  final bool muted;
}

/// "Subtotal ............ 760".
class ReceiptRow extends ReceiptBlock {
  const ReceiptRow(
    this.left,
    this.right, {
    this.bold = false,
    this.muted = false,
    this.size = ReceiptSize.normal,
  });

  final String left;
  final String right;
  final bool bold;
  final bool muted;
  final ReceiptSize size;
}

/// One order line: "2 x  Beef burger ... 760" with its choices underneath.
class ReceiptItem extends ReceiptBlock {
  const ReceiptItem({
    required this.quantity,
    required this.name,
    required this.amount,
    this.details = const <String>[],
  });

  final String quantity;
  final String name;
  final String amount;
  final List<String> details;
}

class ReceiptDivider extends ReceiptBlock {
  const ReceiptDivider({this.dashed = true});

  final bool dashed;
}

class ReceiptGap extends ReceiptBlock {
  const ReceiptGap([this.units = 1]);

  /// Roughly one line of small text per unit.
  final int units;
}

/// What the document is called at the top.
enum ReceiptKind { receipt, bill, cancelled }

class ReceiptDoc {
  const ReceiptDoc({
    required this.blocks,
    required this.kind,
    required this.fileName,
    required this.bangla,
    this.logoUrl,
  });

  final List<ReceiptBlock> blocks;
  final ReceiptKind kind;

  /// Without extension, e.g. `receipt-1001`.
  final String fileName;
  final bool bangla;
  final String? logoUrl;

  /// Builds the receipt of [view] in English or Bangla.
  factory ReceiptDoc.build(OrderView view, {bool bangla = false}) {
    final order = view.order;
    final currency = order.currency;
    String money(num value) => formatMoney(value, currency: currency, bangla: bangla);
    String digits(String text) => bangla ? toBanglaDigits(text) : text;
    String t(String en, String bn) => pick(bangla, en, bn);

    final kind = _kindOf(order);
    final blocks = <ReceiptBlock>[];

    // ---- who we are
    final businessName = _localized(bangla, view.business.nameEn, view.business.nameBn);
    final branchName = _localized(bangla, view.branch.nameEn, view.branch.nameBn);
    if (businessName.isNotEmpty) {
      blocks.add(ReceiptText(businessName, size: ReceiptSize.title, bold: true));
    }
    if (branchName.isNotEmpty && branchName != businessName) {
      blocks.add(ReceiptText(branchName, size: ReceiptSize.large));
    }
    final address = [view.branch.address, view.branch.area]
        .whereType<String>()
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .join(', ');
    if (address.isNotEmpty) blocks.add(ReceiptText(address, size: ReceiptSize.small, muted: true));
    final phone = (view.branch.phone ?? view.business.phone ?? '').trim();
    if (phone.isNotEmpty) {
      blocks.add(ReceiptText('${t('Tel', 'ফোন')}: ${digits(phone)}', size: ReceiptSize.small, muted: true));
    }
    final registration = (view.receipt.taxRegistrationNo ?? '').trim();
    if (registration.isNotEmpty) {
      blocks.add(ReceiptText('${t('Tax reg. no.', 'ট্যাক্স নিবন্ধন নং')}: ${digits(registration)}',
          size: ReceiptSize.small, muted: true));
    }
    final header = _localized(bangla, view.receipt.headerEn, view.receipt.headerBn);
    if (header.isNotEmpty) {
      blocks.add(const ReceiptGap());
      blocks.add(ReceiptText(header, size: ReceiptSize.small));
    }

    // ---- what this is
    blocks.add(const ReceiptGap());
    blocks.add(const ReceiptDivider());
    blocks.add(ReceiptText(_titleOf(kind, bangla), size: ReceiptSize.large, bold: true));
    blocks.add(const ReceiptDivider());

    // ---- the order
    blocks.add(ReceiptRow(t('Order', 'অর্ডার'), digits('#${order.orderNo}'), bold: true));
    final placed = order.placedAt;
    if (placed != null) {
      blocks.add(ReceiptRow(t('Date', 'তারিখ'), receiptDateTime(placed, bangla: bangla)));
    }
    final typeText = orderTypeLabel(order.orderType, bangla: bangla);
    final table = (order.tableName ?? '').trim();
    blocks.add(ReceiptRow(
      t('Type', 'ধরন'),
      order.orderType == 'dine_in' && table.isNotEmpty ? '$typeText, ${t('Table', 'টেবিল')} ${digits(table)}' : typeText,
    ));
    final customer = (order.customerName ?? '').trim();
    if (customer.isNotEmpty) blocks.add(ReceiptRow(t('Customer', 'গ্রাহক'), customer));
    final customerPhone = (order.customerPhone ?? '').trim();
    if (customerPhone.isNotEmpty) {
      blocks.add(ReceiptRow(t('Phone', 'ফোন'), digits(customerPhone)));
    }
    if (order.orderType == 'delivery' && !order.delivery.isEmpty) {
      blocks.add(ReceiptRow(t('Deliver to', 'ঠিকানা'), order.delivery.oneLine));
    }
    final scheduled = order.scheduledFor;
    if (scheduled != null) {
      blocks.add(ReceiptRow(t('For', 'সময়'), receiptDateTime(scheduled, bangla: bangla)));
    }

    // ---- items
    blocks.add(const ReceiptDivider());
    for (final group in groupOrderItems(view.items)) {
      if (group.isCombo) {
        // A combo is one line with the dishes the guest chose listed under it.
        final details = <String>[];
        for (final dish in group.items) {
          final dishName = _localized(bangla, dish.nameEn, dish.nameBn);
          final choices = [
            for (final option in dish.options) _localized(bangla, option.nameEn, option.nameBn),
          ].where((name) => name.isNotEmpty).join(', ');
          details.add('${digits('${dish.quantity} x')} $dishName${choices.isEmpty ? '' : ' ($choices)'}');
        }
        final note = group.items.map((i) => (i.note ?? '').trim()).firstWhere((n) => n.isNotEmpty, orElse: () => '');
        if (note.isNotEmpty) details.add('${t('Note', 'নোট')}: $note');
        final comboName = group.combo!.name(bangla: bangla).trim();
        blocks.add(ReceiptItem(
          quantity: digits('1 x'),
          name: comboName.isEmpty ? t('Combo', 'কম্বো') : comboName,
          amount: money(group.total),
          details: details,
        ));
        continue;
      }
      final item = group.items.first;
      final details = <String>[];
      for (final option in item.options) {
        final name = _localized(bangla, option.nameEn, option.nameBn);
        if (name.isEmpty) continue;
        details.add(option.price > 0 ? '+ $name  ${money(option.price)}' : '+ $name');
      }
      final note = (item.note ?? '').trim();
      if (note.isNotEmpty) details.add('${t('Note', 'নোট')}: $note');
      blocks.add(ReceiptItem(
        quantity: digits('${item.quantity} x'),
        name: _localized(bangla, item.nameEn, item.nameBn),
        amount: money(item.lineTotal),
        details: details,
      ));
    }
    blocks.add(const ReceiptDivider());

    // ---- totals
    blocks.add(ReceiptRow(t('Subtotal', 'সাবটোটাল'), money(order.subtotal)));
    // Every offer, code, points spent and discount of the restaurant on a line of
    // its own. The reason staff gave is for staff and is not printed.
    for (final row in orderDiscountRows(order, bangla: bangla, showReason: false)) {
      blocks.add(ReceiptRow(row.label, '- ${money(row.amount)}'));
    }
    if (order.hasService) {
      blocks.add(ReceiptRow(
        '${t('Service charge', 'সার্ভিস চার্জ')}${_rateSuffix(order.serviceRate, digits)}',
        money(order.serviceCharge),
      ));
    }
    if (order.hasTax) {
      final label = (order.taxLabel ?? '').trim().isEmpty ? t('Tax', 'ট্যাক্স') : order.taxLabel!.trim();
      final suffix = order.taxIncluded
          ? ' (${_rate(order.taxRate, digits)} ${t('included', 'অন্তর্ভুক্ত')})'
          : _rateSuffix(order.taxRate, digits);
      blocks.add(ReceiptRow('$label$suffix', money(order.taxTotal), muted: order.taxIncluded));
    }
    if (order.deliveryCharge > 0) {
      blocks.add(ReceiptRow(t('Delivery', 'ডেলিভারি'), money(order.deliveryCharge)));
    }
    blocks.add(const ReceiptDivider(dashed: false));
    blocks.add(ReceiptRow(t('Total', 'মোট'), money(order.total), bold: true, size: ReceiptSize.large));

    // ---- payments
    final collected = view.collected;
    final refunds = view.refunds;
    if (collected.isNotEmpty || refunds.isNotEmpty) {
      blocks.add(const ReceiptGap());
      for (final p in collected) {
        final label = paymentMethodLabel(p.method, bangla: bangla, channel: p.channel);
        blocks.add(ReceiptRow('${t('Paid', 'পরিশোধ')} - $label', money(p.amount)));
        final tendered = p.tendered;
        final change = p.changeGiven ?? 0;
        if (p.method == 'cash' && tendered != null && change > 0) {
          blocks.add(ReceiptRow(t('Cash received', 'নগদ গ্রহণ'), money(tendered), muted: true, size: ReceiptSize.small));
          blocks.add(ReceiptRow(t('Change', 'ফেরত'), money(change), muted: true, size: ReceiptSize.small));
        }
      }
      for (final p in refunds) {
        final label = paymentMethodLabel(p.method, bangla: bangla, channel: p.channel);
        blocks.add(ReceiptRow('${t('Refund', 'ফেরত')} - $label', '- ${money(p.amount)}'));
      }
    }
    if (order.amountDue >= 0.005 && kind != ReceiptKind.cancelled) {
      blocks.add(const ReceiptGap());
      blocks.add(ReceiptRow(t('Amount due', 'বকেয়া'), money(order.amountDue), bold: true, size: ReceiptSize.large));
    } else if (kind == ReceiptKind.receipt && collected.isNotEmpty) {
      blocks.add(const ReceiptGap());
      blocks.add(ReceiptText(t('PAID IN FULL', 'সম্পূর্ণ পরিশোধিত'), bold: true, size: ReceiptSize.large));
    } else if (kind == ReceiptKind.cancelled) {
      final reason = (order.cancelReason ?? '').trim();
      if (reason.isNotEmpty) {
        blocks.add(const ReceiptGap());
        blocks.add(ReceiptText('${t('Reason', 'কারণ')}: $reason', size: ReceiptSize.small, muted: true));
      }
    }
    if (order.itemSavings > 0) {
      blocks.add(const ReceiptGap());
      blocks.add(ReceiptText(
        t('You saved ${money(order.itemSavings)} with item offers',
            'আইটেম অফারে আপনি ${money(order.itemSavings)} সাশ্রয় করেছেন'),
        size: ReceiptSize.small,
        muted: true,
      ));
    }

    // ---- footer
    final footer = _localized(bangla, view.receipt.footerEn, view.receipt.footerBn);
    blocks.add(const ReceiptGap());
    blocks.add(const ReceiptDivider());
    if (footer.isNotEmpty) blocks.add(ReceiptText(footer, size: ReceiptSize.small));
    blocks.add(ReceiptText(
      t('Thank you for ordering with us', 'আমাদের সাথে অর্ডার করার জন্য ধন্যবাদ'),
      size: ReceiptSize.small,
      muted: true,
    ));

    return ReceiptDoc(
      blocks: blocks,
      kind: kind,
      fileName: 'receipt-${order.orderNo}',
      bangla: bangla,
      logoUrl: (view.business.logoUrl ?? '').trim().isEmpty ? null : view.business.logoUrl,
    );
  }

  /// The same receipt as text for a chat message. [trackingUrl], when given, is
  /// added so the customer can follow the order.
  String toPlainText({String? trackingUrl}) {
    final lines = <String>[];
    void add(String line) {
      if (line.isEmpty && (lines.isEmpty || lines.last.isEmpty)) return;
      lines.add(line);
    }

    for (final block in blocks) {
      switch (block) {
        case ReceiptText():
          add(block.text);
        case ReceiptRow():
          add(block.right.isEmpty ? block.left : '${block.left}: ${block.right}');
        case ReceiptItem():
          add('${block.quantity} ${block.name}  ${block.amount}');
          for (final detail in block.details) {
            add('   $detail');
          }
        case ReceiptDivider():
          add('----------------');
        case ReceiptGap():
          add('');
      }
    }
    final link = trackingUrl?.trim() ?? '';
    if (link.isNotEmpty) {
      add('');
      add('${pick(bangla, 'Follow your order', 'অর্ডারের অবস্থা দেখুন')}: $link');
    }
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return lines.join('\n');
  }
}

ReceiptKind _kindOf(OrderHeader order) {
  if (order.status == OrderStatus.cancelled || order.status == OrderStatus.rejected) {
    return ReceiptKind.cancelled;
  }
  return order.amountDue >= 0.005 ? ReceiptKind.bill : ReceiptKind.receipt;
}

String _titleOf(ReceiptKind kind, bool bangla) {
  switch (kind) {
    case ReceiptKind.receipt:
      return pick(bangla, 'RECEIPT', 'রশিদ');
    case ReceiptKind.bill:
      return pick(bangla, 'BILL', 'বিল');
    case ReceiptKind.cancelled:
      return pick(bangla, 'CANCELLED ORDER', 'বাতিল অর্ডার');
  }
}

/// The text in the wanted language, or the other one when it is empty.
String _localized(bool bangla, String? en, String? bn) {
  final e = en?.trim() ?? '';
  final b = bn?.trim() ?? '';
  if (bangla) return b.isNotEmpty ? b : e;
  return e.isNotEmpty ? e : b;
}

String _rate(double rate, String Function(String) digits) {
  final text = rate == rate.roundToDouble() ? rate.toStringAsFixed(0) : rate.toString();
  return digits('$text%');
}

String _rateSuffix(double rate, String Function(String) digits) =>
    rate > 0 ? ' (${_rate(rate, digits)})' : '';

/// "26 Nov 2026, 5:30 PM" (local time of the device).
String receiptDateTime(DateTime time, {bool bangla = false}) {
  final t = time.toLocal();
  final text = '${formatDay(t)} ${t.year}, ${formatClock(t)}';
  if (!bangla) return text;
  return '${formatDay(t, bangla: true)} ${toBanglaDigits('${t.year}')}, ${formatClock(t, bangla: true)}';
}
