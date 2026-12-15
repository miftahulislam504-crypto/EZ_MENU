import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/logic/bd_phone.dart';
import '../../core/supabase/error_text.dart';
import '../../core/utils/launch.dart';
import '../../core/utils/public_links.dart';
import '../../core/widgets/widgets.dart';
import '../ordering/order_models.dart';
import '../orders/orders_repository.dart';
import '../qr/qr_assets.dart';
import '../qr/qr_render.dart' show loadLogoImage;
import 'receipt_doc.dart';
import 'receipt_pdf.dart';
import 'receipt_render.dart';

/// Opens the receipt of [view]: a preview in English or Bangla, then print,
/// share, save, or send it to the customer on WhatsApp.
Future<void> showReceiptSheet(BuildContext context, WidgetRef ref, OrderView view) {
  return showAppSheet<void>(
    context,
    title: 'Receipt',
    builder: (_) => ReceiptSheet(view: view),
  );
}

/// The customer's own copy, opened from the order page. Same preview, print
/// and share tools; no WhatsApp to the customer (they are the customer), no
/// call for the tracking token (the page already has it) and the buttons
/// follow the language of the menu.
Future<void> showCustomerReceiptSheet(
  BuildContext context,
  OrderView view, {
  required bool bangla,
  required String trackingUrl,
}) {
  return showAppSheet<void>(
    context,
    title: bangla ? 'রশিদ' : 'Receipt',
    builder: (_) => ReceiptSheet(
      view: view,
      customerMode: true,
      uiBangla: bangla,
      trackingUrl: trackingUrl,
    ),
  );
}

class ReceiptSheet extends ConsumerStatefulWidget {
  const ReceiptSheet({
    super.key,
    required this.view,
    this.customerMode = false,
    this.uiBangla = false,
    this.trackingUrl,
  });

  final OrderView view;

  /// Opened by the customer on their order page, not by staff.
  final bool customerMode;

  /// Labels in Bangla (customer mode only; the dashboard is English).
  final bool uiBangla;

  /// The order page link put in the text versions (customer mode).
  final String? trackingUrl;

  @override
  ConsumerState<ReceiptSheet> createState() => _ReceiptSheetState();
}

class _ReceiptSheetState extends ConsumerState<ReceiptSheet> {
  late bool _bangla = widget.customerMode ? widget.uiBangla : widget.view.order.language == 'bn';
  ReceiptPaper _paper = ReceiptPaper.roll80;
  ReceiptDoc? _doc;
  RenderedReceipt? _rendered;
  Object? _error;
  bool _loading = true;
  bool _working = false;
  int _generation = 0;
  ui.Image? _logo;
  bool _logoTried = false;
  Uint8List? _pdf;
  String? _trackingUrl;
  bool _trackingTried = false;

  @override
  void initState() {
    super.initState();
    _render();
  }

  String _t(String en, String bn) => widget.uiBangla ? bn : en;

  Future<void> _render() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _pdf = null;
    });
    try {
      final doc = ReceiptDoc.build(widget.view, bangla: _bangla);
      if (!_logoTried) {
        _logoTried = true;
        _logo = await loadLogoImage(doc.logoUrl).timeout(
          const Duration(seconds: 4),
          onTimeout: () => null,
        );
      }
      final rendered = await renderReceipt(doc, paper: _paper, logo: _logo);
      if (!mounted || generation != _generation) return;
      setState(() {
        _doc = doc;
        _rendered = rendered;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<Uint8List> _pdfBytes() async {
    final cached = _pdf;
    if (cached != null) return cached;
    final pdf = await buildReceiptPdf(
      _rendered!,
      paper: _paper,
      title: 'Receipt ${widget.view.order.orderNo}',
    );
    _pdf = pdf;
    return pdf;
  }

  /// Runs [action] while the buttons are disabled and shows a failure.
  Future<void> _run(Future<void> Function() action) async {
    if (_working || _rendered == null) return;
    setState(() => _working = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showToast(context, friendlyError(e), isError: true);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _print() => _run(() async {
        final pdf = await _pdfBytes();
        await printReceiptPdf(
          pdf,
          receipt: _rendered!,
          paper: _paper,
          name: 'Receipt ${widget.view.order.orderNo}',
        );
      });

  Future<void> _sharePdf() => _run(() async {
        final pdf = await _pdfBytes();
        await shareReceiptPdf(pdf, _doc!.fileName);
      });

  Future<void> _savePdf() => _run(() async {
        final pdf = await _pdfBytes();
        if (!mounted) return;
        await saveQrFile(
          context,
          name: _doc!.fileName,
          bytes: pdf,
          kind: QrFileKind.pdf,
          successMessage: _t('Receipt saved as PDF', 'রশিদ PDF হিসেবে সংরক্ষিত হয়েছে'),
        );
      });

  Future<void> _saveImage() => _run(() async {
        await saveQrFile(
          context,
          name: _doc!.fileName,
          bytes: _rendered!.png,
          kind: QrFileKind.png,
          successMessage: _t('Receipt saved as an image', 'রশিদ ছবি হিসেবে সংরক্ষিত হয়েছে'),
        );
      });

  /// The customer's tracking link, read once. Staff views do not carry the
  /// token, so a failure just leaves the link out of the message.
  Future<String?> _tracking() async {
    if (widget.customerMode) return widget.trackingUrl;
    if (_trackingTried) return _trackingUrl;
    _trackingTried = true;
    try {
      final token = await ref.read(ordersRepositoryProvider).publicToken(widget.view.order.id);
      if (token != null) _trackingUrl = PublicLinks.order(token);
    } catch (_) {
      _trackingUrl = null;
    }
    return _trackingUrl;
  }

  Future<String> _text() async {
    final link = await _tracking();
    return _doc!.toPlainText(trackingUrl: link);
  }

  Future<void> _whatsapp(String phone) => _run(() async {
        final base = BdPhone.whatsappLink(phone);
        if (base == null) return;
        final text = await _text();
        final ok = await openUrl('$base?text=${Uri.encodeComponent(text)}');
        if (!ok && mounted) showToast(context, 'Could not open WhatsApp', isError: true);
      });

  Future<void> _shareText() => _run(() async {
        final text = await _text();
        await Share.share(text, subject: 'Receipt ${widget.view.order.orderNo}');
      });

  Future<void> _copyText() => _run(() async {
        final text = await _text();
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) showToast(context, _t('Receipt text copied', 'রশিদের লেখা কপি হয়েছে'));
      });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = (widget.view.order.customerPhone ?? '').trim();
    final canWhatsApp = !widget.customerMode && BdPhone.whatsappLink(phone) != null;
    final ready = _rendered != null && !_loading;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SegmentedChoice<bool>(
                  options: const [
                    ChoiceOption(value: false, label: 'English'),
                    ChoiceOption(value: true, label: 'বাংলা'),
                  ],
                  value: _bangla,
                  onChanged: (value) {
                    if (value == _bangla) return;
                    setState(() => _bangla = value);
                    _render();
                  },
                ),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: SegmentedChoice<ReceiptPaper>(
                  options: [
                    for (final paper in ReceiptPaper.values)
                      ChoiceOption(value: paper, label: paper.label),
                  ],
                  value: _paper,
                  onChanged: (value) {
                    if (value == _paper) return;
                    setState(() => _paper = value);
                    _render();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          _preview(palette),
          const SizedBox(height: Sp.lg),
          AppButton(
            label: _t('Print', 'প্রিন্ট'),
            icon: Icons.print_rounded,
            expand: true,
            loading: _working,
            onPressed: ready ? _print : null,
          ),
          if (canWhatsApp) ...[
            const SizedBox(height: Sp.sm),
            AppButton(
              label: 'Send to customer on WhatsApp',
              icon: Icons.chat_rounded,
              kind: AppButtonKind.tonal,
              expand: true,
              onPressed: ready && !_working ? () => _whatsapp(phone) : null,
            ),
          ],
          const SizedBox(height: Sp.sm),
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            alignment: WrapAlignment.center,
            children: [
              AppButton(
                label: _t('Share PDF', 'PDF শেয়ার'),
                icon: Icons.ios_share_rounded,
                kind: AppButtonKind.secondary,
                onPressed: ready && !_working ? _sharePdf : null,
              ),
              AppButton(
                label: _t('Download PDF', 'PDF ডাউনলোড'),
                icon: Icons.picture_as_pdf_outlined,
                kind: AppButtonKind.secondary,
                onPressed: ready && !_working ? _savePdf : null,
              ),
              AppButton(
                label: _t('Save image', 'ছবি সংরক্ষণ'),
                icon: Icons.image_outlined,
                kind: AppButtonKind.secondary,
                onPressed: ready && !_working ? _saveImage : null,
              ),
              AppButton(
                label: _t('Share text', 'লেখা শেয়ার'),
                icon: Icons.share_outlined,
                kind: AppButtonKind.secondary,
                onPressed: ready && !_working ? _shareText : null,
              ),
              AppButton(
                label: _t('Copy text', 'লেখা কপি'),
                icon: Icons.copy_rounded,
                kind: AppButtonKind.secondary,
                onPressed: ready && !_working ? _copyText : null,
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          Text(
            widget.customerMode
                ? _t('The text versions include the link to this order page.',
                    'লেখার সংস্করণে এই অর্ডার পেজের লিংক থাকবে।')
                : 'The text versions include the customer\'s order tracking link, so they can follow the order.',
            textAlign: TextAlign.center,
            style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
          ),
        ],
      ),
    );
  }

  Widget _preview(AppPalette palette) {
    final rendered = _rendered;
    if (_error != null && rendered == null) {
      return ErrorState(
        title: _t('Could not prepare the receipt', 'রশিদ তৈরি করা যায়নি'),
        message: friendlyError(_error!),
        onRetry: _render,
      );
    }
    if (rendered == null) {
      return SizedBox(height: 280, child: LoadingView(message: _t('Preparing the receipt', 'রশিদ তৈরি হচ্ছে')));
    }
    return Opacity(
      opacity: _loading ? 0.5 : 1,
      child: Center(
        child: Container(
          constraints: BoxConstraints(maxWidth: _paper == ReceiptPaper.roll80 ? 340 : 460),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(Rad.control),
            border: Border.all(color: palette.line),
            boxShadow: const [
              BoxShadow(color: Color(0x14000000), blurRadius: 14, offset: Offset(0, 6)),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.memory(
            rendered.png,
            fit: BoxFit.fitWidth,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            semanticLabel: 'Receipt preview',
          ),
        ),
      ),
    );
  }
}
