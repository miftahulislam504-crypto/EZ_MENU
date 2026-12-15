import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../app/routes.dart';
import '../../../core/logic/bd_phone.dart';
import '../../../core/logic/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/launch.dart';
import '../../account/customer_token.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../../public_menu/widgets/menu_sheet.dart';
import '../cart_builders.dart';
import '../cart_logic.dart';
import '../growth_logic.dart';
import '../order_labels.dart';
import '../order_memory.dart';
import '../order_models.dart';
import '../ordering_repository.dart';
import '../ordering_session.dart';
import 'checkout_parts.dart';
import 'checkout_savings.dart';

/// Checkout: how the customer gets the order, when, their details and how they
/// pay. The price shown comes from the server (`quote_order`) every time
/// something changes; the app never works out tax, service charge or delivery.
class CheckoutSheet extends ConsumerStatefulWidget {
  const CheckoutSheet({
    super.key,
    required this.session,
    required this.onClose,
    required this.onBack,
    this.businessId,
  });

  final OrderingSession session;
  final VoidCallback onClose;

  /// The restaurant, used to find the signed in customer (points and offers).
  final String? businessId;

  /// Back to the cart.
  final VoidCallback onBack;

  @override
  ConsumerState<CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends ConsumerState<CheckoutSheet> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _district = TextEditingController();
  final TextEditingController _thana = TextEditingController();
  final TextEditingController _area = TextEditingController();
  final TextEditingController _address = TextEditingController();
  final TextEditingController _instructions = TextEditingController();
  final TextEditingController _note = TextEditingController();

  late OrderType _type;
  String? _payment;
  String? _zoneId;
  bool _later = false;
  DateTime? _slot;
  int _slotDay = 0;
  List<DateTime> _slots = const <DateTime>[];
  bool _remember = true;

  String? _promo;
  int _redeem = 0;

  OrderQuote? _quote;
  bool _quoting = false;
  bool _quoteFailed = false;
  int _quoteSeq = 0;
  Timer? _debounce;

  bool _placing = false;
  bool _submitted = false;
  String? _requestId;
  String? _placeError;
  List<String> _placeBlockers = const <String>[];
  List<QuoteIssue>? _placeIssues;

  OrderingSession get _session => widget.session;
  OrderOptions get _options => _session.options;

  @override
  void initState() {
    super.initState();
    _type = _session.defaultType ?? OrderType.takeaway;
    _session.cart.addListener(_onCartChanged);
    _loadProfile();
    if (_options.scheduleAllowed) _loadSlots();
    _requote(immediate: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _session.cart.removeListener(_onCartChanged);
    for (final c in [_name, _phone, _email, _district, _thana, _area, _address, _instructions, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---- loading ----------------------------------------------------------------------

  Future<void> _loadProfile() async {
    final profile = await OrderMemory.loadProfile();
    if (!mounted) return;
    void fill(TextEditingController c, String value) {
      if (c.text.isEmpty && value.isNotEmpty) c.text = value;
    }

    setState(() {
      fill(_name, profile.name);
      fill(_phone, profile.phone);
      fill(_email, profile.email);
      fill(_district, profile.district);
      fill(_thana, profile.thana);
      fill(_area, profile.area);
      fill(_address, profile.address);
      fill(_instructions, profile.instructions);
    });
  }

  Future<void> _loadSlots() async {
    try {
      final slots = await ref.read(orderingRepositoryProvider).slots(_session.branchId);
      if (!mounted) return;
      setState(() => _slots = slots);
    } catch (_) {
      // Without slots the customer can still order for now.
    }
  }

  void _onCartChanged() {
    if (!mounted) return;
    if (_session.cart.isEmpty) {
      widget.onBack();
      return;
    }
    setState(() => _placeIssues = null);
    _requote();
  }

  // ---- pricing ----------------------------------------------------------------------

  void _requote({bool immediate = false}) {
    _debounce?.cancel();
    if (_session.cart.isEmpty) return;
    if (immediate) {
      _runQuote();
    } else {
      _debounce = Timer(const Duration(milliseconds: 350), _runQuote);
    }
  }

  String? get _customerToken {
    final id = widget.businessId;
    return id == null ? null : ref.read(customerTokenProvider(id));
  }

  void _applyCode(String code) {
    setState(() => _promo = code.trim().toUpperCase());
    _requote(immediate: true);
  }

  void _removeCode() {
    setState(() => _promo = null);
    _requote(immediate: true);
  }

  void _setRedeem(int points) {
    setState(() => _redeem = points < 0 ? 0 : points);
    _requote();
  }

  Future<void> _runQuote() async {
    final seq = ++_quoteSeq;
    if (mounted) setState(() => _quoting = true);
    try {
      final quote = await ref.read(orderingRepositoryProvider).quote(
            branchId: _session.branchId,
            orderType: _type,
            lines: cartToRpc(_session.cart.lines),
            zoneId: _type == OrderType.delivery ? _zoneId : null,
            scheduledFor: _later ? _slot : null,
            promoCode: _promo,
            customerToken: _customerToken,
            redeemPoints: _redeem,
            phone: _normalizedPhone,
          );
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quote = quote;
        _quoting = false;
        _quoteFailed = false;
        _ensurePayment();
        // A closed kitchen that takes later orders: move to the time picker.
        if (!_later && _options.scheduleAllowed && quote.blockers.contains('schedule_required')) {
          _later = true;
        }
      });
    } catch (_) {
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quoting = false;
        _quoteFailed = true;
      });
    }
  }

  // ---- payment choices ----------------------------------------------------------------

  bool get _quoteHasPayment {
    final q = _quote;
    return q != null && (q.cashAvailable || q.onlineAvailable);
  }

  bool get _cashOk {
    if (_quoteHasPayment) return _quote!.cashAvailable;
    final p = _options.payment;
    return p.cashTypes.contains(_type.wire) && !p.onlineRequiredTypes.contains(_type.wire);
  }

  bool get _onlineOk => _quoteHasPayment ? _quote!.onlineAvailable : _options.payment.online;

  int get _advancePercent {
    final q = _quote;
    if (q != null && _quoteHasPayment) return q.advancePercent;
    return _options.payment.advancePercent;
  }

  void _ensurePayment() {
    if (_payment == 'cash' && !_cashOk && _onlineOk) _payment = 'online';
    if (_payment == 'online' && !_onlineOk && _cashOk) _payment = 'cash';
    if (_payment == null) {
      if (_cashOk) {
        _payment = 'cash';
      } else if (_onlineOk) {
        _payment = 'online';
      }
    }
  }

  // ---- choices made by the customer ------------------------------------------------------

  void _pickType(OrderType type) {
    if (type == _type) return;
    setState(() {
      _type = type;
      _placeBlockers = const <String>[];
      _placeError = null;
      _ensurePayment();
    });
    _requote();
  }

  void _pickZone(String? id) {
    setState(() {
      _zoneId = id;
      _placeBlockers = const <String>[];
    });
    _requote();
  }

  void _pickAsap() {
    setState(() {
      _later = false;
      _slot = null;
      _placeBlockers = const <String>[];
    });
    _requote();
  }

  void _pickLater() {
    setState(() => _later = true);
  }

  void _pickSlot(DateTime slot) {
    setState(() {
      _slot = slot;
      _placeBlockers = const <String>[];
    });
    _requote();
  }

  // ---- placing the order ---------------------------------------------------------------

  bool get _needsName =>
      _type == OrderType.takeaway || _type == OrderType.delivery || _options.requireNameDineIn;

  bool get _needsPhone =>
      _type == OrderType.takeaway || _type == OrderType.delivery || _options.requirePhoneDineIn;

  String? get _normalizedPhone => BdPhone.normalize(_phone.text);

  /// Checks the form before asking the server, so obvious gaps are shown at once.
  List<String> _localProblems() {
    final codes = <String>[];
    if (_needsName && _name.text.trim().isEmpty) codes.add('name_required');
    final phoneText = _phone.text.trim();
    if (phoneText.isEmpty) {
      if (_needsPhone) codes.add('phone_required');
    } else if (_normalizedPhone == null) {
      codes.add('phone_invalid');
    }
    if (_type == OrderType.delivery) {
      if (_address.text.trim().isEmpty) codes.add('address_required');
      if (_options.zones.isNotEmpty && _options.deliveryOutOfZone == 'block' && _zoneId == null) {
        codes.add('zone_required');
      }
    }
    if (_later && _slot == null) codes.add('schedule_required');
    if (_payment == null) codes.add('payment_invalid');
    return codes;
  }

  String? _fieldError(String code) {
    if (!_submitted) return null;
    return _localProblems().contains(code)
        ? blockerText(code, bangla: context.menu.bangla, currency: _options.currency)
        : null;
  }

  Future<void> _place() async {
    if (_placing) return;
    final menu = context.menu;
    FocusScope.of(context).unfocus();
    setState(() {
      _submitted = true;
      _placeError = null;
      _placeBlockers = const <String>[];
    });
    if (_localProblems().isNotEmpty) return;

    setState(() => _placing = true);
    final repo = ref.read(orderingRepositoryProvider);
    _requestId ??= const Uuid().v4();
    PlaceResult result;
    try {
      result = await repo.place(
        PlaceRequest(
          branchId: _session.branchId,
          orderType: _type,
          lines: cartToRpc(_session.cart.lines),
          paymentMethod: _payment ?? 'cash',
          language: menu.bangla ? 'bn' : 'en',
          clientRequestId: _requestId!,
          name: _text(_name),
          phone: _normalizedPhone,
          email: _text(_email),
          qrToken: _session.qrToken,
          note: _text(_note),
          zoneId: _type == OrderType.delivery ? _zoneId : null,
          district: _type == OrderType.delivery ? _text(_district) : null,
          thana: _type == OrderType.delivery ? _text(_thana) : null,
          area: _type == OrderType.delivery ? _text(_area) : null,
          address: _type == OrderType.delivery ? _text(_address) : null,
          instructions: _type == OrderType.delivery ? _text(_instructions) : null,
          scheduledFor: _later ? _slot : null,
          promoCode: _promo,
          customerToken: _customerToken,
          redeemPoints: _redeem,
        ),
      );
    } catch (error) {
      // The request may or may not have reached the server; the same request
      // id makes a retry safe.
      if (!mounted) return;
      setState(() {
        _placing = false;
        _placeError = customerErrorText(error, bangla: menu.bangla);
      });
      return;
    }
    if (!mounted) return;

    final order = result.order;
    if (!result.ok || order == null) {
      _requestId = null;
      setState(() {
        _placing = false;
        _placeBlockers = result.blockers;
        _placeIssues = result.issues.isEmpty ? null : result.issues;
        if (result.quote != null) _quote = result.quote;
        if (result.blockers.isEmpty && result.issues.isEmpty) {
          _placeError = pick(menu.bangla, 'This order could not be placed. Please try again.',
              'অর্ডারটি দেওয়া যায়নি। আবার চেষ্টা করুন।');
        }
      });
      return;
    }
    await _afterPlaced(order, menu.bangla);
  }

  String? _text(TextEditingController c) {
    final value = c.text.trim();
    return value.isEmpty ? null : value;
  }

  Future<void> _afterPlaced(PlacedOrder order, bool bangla) async {
    if (_remember) {
      await OrderMemory.saveProfile(CheckoutProfile(
        name: _name.text.trim(),
        phone: _normalizedPhone ?? _phone.text.trim(),
        email: _email.text.trim(),
        district: _district.text.trim(),
        thana: _thana.text.trim(),
        area: _area.text.trim(),
        address: _address.text.trim(),
        instructions: _instructions.text.trim(),
      ));
    }
    await OrderMemory.remember(RecentOrder(
      token: order.publicToken,
      orderNo: order.orderNo,
      placedAt: DateTime.now(),
      branchId: _session.branchId,
      total: order.total,
      currency: order.currency,
    ));
    _session.cart.removeListener(_onCartChanged);
    _session.cart.clear();
    if (!mounted) return;

    // Online payment with no advance share: go straight to the payment page.
    // Anything that goes wrong falls back to the order page, which has the
    // pay button.
    final needsPayment = order.paymentMethod == 'online' && order.paymentStatus != 'paid';
    if (needsPayment && _advancePercent <= 0) {
      try {
        final url = await ref
            .read(orderingRepositoryProvider)
            .startOnlinePayment(order.publicToken, choice: 'full');
        await openUrlSameTab(url);
      } catch (_) {}
    }
    if (!mounted) return;
    context.go(AppRoutes.publicOrder(order.publicToken));
  }

  // ---- build --------------------------------------------------------------------------------

  List<QuoteIssue> get _issues => _placeIssues ?? _quote?.issues ?? const <QuoteIssue>[];

  QuoteIssue? _issueFor(int index) {
    for (final issue in _issues) {
      if (issue.line == index) return issue;
    }
    return null;
  }

  List<String> _noticeMessages(bool bangla) {
    final codes = <String>[];
    void add(Iterable<String> items) {
      for (final code in items) {
        if (!codes.contains(code)) codes.add(code);
      }
    }

    if (_submitted) add(_localProblems());
    add(_placeBlockers);
    add(_quote?.blockers ?? const <String>[]);
    final minOrder = _quote?.minOrder ?? _options.minOrder;
    return [
      for (final code in codes)
        blockerText(code, bangla: bangla, minOrder: minOrder, currency: _options.currency),
      if (_issues.isNotEmpty)
        pick(bangla, 'Some items in your cart need attention.', 'কার্টের কিছু আইটেমে সমস্যা আছে।'),
      if (_placeError != null) _placeError!,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final types = _session.availableTypes;
    final messages = _noticeMessages(bangla);

    return MenuSheetFrame(
      title: pick(bangla, 'Checkout', 'চেকআউট'),
      onClose: widget.onClose,
      footer: _footer(menu, messages),
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _placing ? null : widget.onBack,
                style: TextButton.styleFrom(
                  foregroundColor: menu.accent,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: Text(
                  pick(bangla, 'Back to cart', 'কার্টে ফিরুন'),
                  style: menu.text(13, weight: FontWeight.w700, color: menu.accent),
                ),
              ),
            ),
            _typeSection(menu, types),
            if (_options.scheduleAllowed) _whenSection(menu),
            _detailsSection(menu),
            if (_type == OrderType.delivery) _deliverySection(menu),
            _noteSection(menu),
            _paymentSection(menu),
            _savingsSection(menu),
            _summarySection(menu),
            const SizedBox(height: 14),
            _RememberRow(
              value: _remember,
              onChanged: (value) => setState(() => _remember = value),
            ),
          ],
        ),
      ),
    );
  }

  // ---- sections --------------------------------------------------------------------------------

  Widget _typeSection(MenuLook menu, List<OrderType> types) {
    final bangla = menu.bangla;
    IconData iconFor(OrderType type) {
      switch (type) {
        case OrderType.dineIn:
          return Icons.table_restaurant_outlined;
        case OrderType.takeaway:
          return Icons.shopping_bag_outlined;
        case OrderType.delivery:
          return Icons.delivery_dining_outlined;
      }
    }

    return CheckoutSection(
      title: pick(bangla, 'How would you like your order?', 'অর্ডার কীভাবে নিতে চান?'),
      child: Column(
        children: [
          for (final type in types) ...[
            ChoiceTile(
              selected: type == _type,
              onTap: _placing ? null : () => _pickType(type),
              icon: iconFor(type),
              title: type == OrderType.dineIn && _session.hasTable
                  ? '${orderTypeLabel(type.wire, bangla: bangla)} - ${pick(bangla, 'Table', 'টেবিল')} ${_session.tableName}'
                  : orderTypeLabel(type.wire, bangla: bangla),
              subtitle: orderTypeHint(type, bangla: bangla),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _whenSection(MenuLook menu) {
    final bangla = menu.bangla;
    final days = <DateTime>[];
    for (final slot in _slots) {
      if (!days.any((d) => d.year == slot.year && d.month == slot.month && d.day == slot.day)) {
        days.add(slot);
      }
    }
    final dayIndex = _slotDay.clamp(0, days.isEmpty ? 0 : days.length - 1);
    final daySlots = days.isEmpty
        ? const <DateTime>[]
        : [
            for (final slot in _slots)
              if (slot.year == days[dayIndex].year &&
                  slot.month == days[dayIndex].month &&
                  slot.day == days[dayIndex].day)
                slot,
          ];

    return CheckoutSection(
      title: pick(bangla, 'When?', 'কখন?'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PickChip(
                label: pick(bangla, 'As soon as possible', 'যত দ্রুত সম্ভব'),
                selected: !_later,
                onTap: _placing ? () {} : _pickAsap,
              ),
              PickChip(
                label: pick(bangla, 'Later', 'পরে'),
                selected: _later,
                onTap: _placing ? () {} : _pickLater,
              ),
            ],
          ),
          if (_later) ...[
            const SizedBox(height: 12),
            if (_slots.isEmpty)
              Text(
                pick(bangla, 'No time slots are available right now.', 'এখন কোনো সময় পাওয়া যাচ্ছে না।'),
                style: menu.text(13, color: menu.palette.muted),
              )
            else ...[
              SizedBox(
                height: 38,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: days.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => PickChip(
                    label: i == 0
                        ? pick(bangla, 'Today', 'আজ')
                        : formatDay(days[i], bangla: bangla),
                    selected: i == dayIndex,
                    onTap: () => setState(() => _slotDay = i),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final slot in daySlots)
                    PickChip(
                      label: formatClock(slot, bangla: bangla),
                      selected: _slot != null && _slot!.isAtSameMomentAs(slot),
                      onTap: () => _pickSlot(slot),
                    ),
                ],
              ),
              if (_submitted && _slot == null) ...[
                const SizedBox(height: 8),
                Text(
                  blockerText('schedule_required', bangla: bangla),
                  style: menu.text(12, color: menu.palette.closed),
                ),
              ],
            ],
          ],
        ],
      ),
    );
  }

  Widget _detailsSection(MenuLook menu) {
    final bangla = menu.bangla;
    return CheckoutSection(
      title: pick(bangla, 'Your details', 'আপনার তথ্য'),
      hint: _type == OrderType.dineIn
          ? pick(bangla, 'We use these only for this order.', 'এই অর্ডারের জন্যই এগুলো ব্যবহার করা হবে।')
          : pick(bangla, 'So the restaurant can reach you about this order.',
              'অর্ডার নিয়ে রেস্টুরেন্ট যাতে যোগাযোগ করতে পারে।'),
      child: Column(
        children: [
          CheckoutField(
            label: pick(bangla, 'Name', 'নাম'),
            controller: _name,
            optional: !_needsName,
            maxLength: 80,
            autofillHints: const [AutofillHints.name],
            error: _fieldError('name_required'),
            onChanged: (_) => setState(() {}),
          ),
          CheckoutField(
            label: pick(bangla, 'Mobile number', 'মোবাইল নম্বর'),
            controller: _phone,
            optional: !_needsPhone,
            hint: '01XXXXXXXXX',
            keyboardType: TextInputType.phone,
            maxLength: 20,
            autofillHints: const [AutofillHints.telephoneNumber],
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9০-৯+\-\s()]'))],
            error: _fieldError('phone_required') ?? _fieldError('phone_invalid'),
            onChanged: (_) => setState(() {}),
          ),
          CheckoutField(
            label: pick(bangla, 'Email', 'ইমেইল'),
            controller: _email,
            optional: true,
            hint: pick(bangla, 'For a copy of your receipt', 'রসিদের কপি পেতে'),
            keyboardType: TextInputType.emailAddress,
            maxLength: 120,
            autofillHints: const [AutofillHints.email],
          ),
        ],
      ),
    );
  }

  Widget _deliverySection(MenuLook menu) {
    final bangla = menu.bangla;
    final zones = _options.zones;
    final allowOther = _options.deliveryOutOfZone != 'block';
    String zoneName(DeliveryZone z) =>
        (bangla ? (z.nameBn ?? z.nameEn) : (z.nameEn ?? z.nameBn)) ?? '';
    String chargeText(double charge) => charge <= 0
        ? pick(bangla, 'Free', 'ফ্রি')
        : formatMoney(charge, currency: menu.currency, bangla: bangla);

    return CheckoutSection(
      title: pick(bangla, 'Delivery address', 'ডেলিভারির ঠিকানা'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (zones.isNotEmpty) ...[
            Text(pick(bangla, 'Delivery area', 'ডেলিভারি এলাকা'),
                style: menu.text(13, weight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final zone in zones) ...[
              ChoiceTile(
                selected: _zoneId == zone.id,
                onTap: _placing ? null : () => _pickZone(zone.id),
                title: zoneName(zone),
                subtitle: zone.etaMin > 0
                    ? pick(bangla, 'About ${formatMinutes(zone.etaMin)}',
                        'প্রায় ${formatMinutes(zone.etaMin, bangla: true)}')
                    : null,
                trailing: chargeText(zone.charge),
              ),
              const SizedBox(height: 8),
            ],
            if (allowOther) ...[
              ChoiceTile(
                selected: _zoneId == null,
                onTap: _placing ? null : () => _pickZone(null),
                title: pick(bangla, 'Another area', 'অন্য এলাকা'),
                trailing: chargeText(_options.deliveryDefaultCharge),
              ),
              const SizedBox(height: 8),
            ],
            if (_submitted && _localProblems().contains('zone_required'))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  blockerText('zone_required', bangla: bangla),
                  style: menu.text(12, color: menu.palette.closed),
                ),
              ),
            const SizedBox(height: 4),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: CheckoutField(
                  label: pick(bangla, 'District', 'জেলা'),
                  controller: _district,
                  optional: true,
                  maxLength: 80,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: CheckoutField(
                  label: pick(bangla, 'Thana', 'থানা'),
                  controller: _thana,
                  optional: true,
                  maxLength: 80,
                ),
              ),
            ],
          ),
          CheckoutField(
            label: pick(bangla, 'Area or locality', 'এলাকা'),
            controller: _area,
            optional: true,
            maxLength: 120,
          ),
          CheckoutField(
            label: pick(bangla, 'Full address', 'পূর্ণ ঠিকানা'),
            controller: _address,
            hint: pick(bangla, 'House, road, flat', 'বাড়ি, রোড, ফ্ল্যাট'),
            maxLines: 3,
            maxLength: 300,
            autofillHints: const [AutofillHints.fullStreetAddress],
            error: _fieldError('address_required'),
            onChanged: (_) => setState(() {}),
          ),
          CheckoutField(
            label: pick(bangla, 'Instructions for the rider', 'রাইডারের জন্য নির্দেশনা'),
            controller: _instructions,
            optional: true,
            hint: pick(bangla, 'Landmark, floor, gate', 'ল্যান্ডমার্ক, ফ্লোর, গেট'),
            maxLines: 2,
            maxLength: 300,
          ),
        ],
      ),
    );
  }

  Widget _noteSection(MenuLook menu) {
    final bangla = menu.bangla;
    return CheckoutSection(
      title: pick(bangla, 'Note for the restaurant', 'রেস্টুরেন্টের জন্য নোট'),
      child: CheckoutField(
        label: pick(bangla, 'Anything we should know?', 'কিছু জানানোর আছে?'),
        controller: _note,
        optional: true,
        maxLines: 2,
        maxLength: 300,
        textInputAction: TextInputAction.done,
      ),
    );
  }

  Widget _paymentSection(MenuLook menu) {
    final bangla = menu.bangla;
    final cashOk = _cashOk;
    final onlineOk = _onlineOk;
    final advance = _advancePercent;

    String cashTitle() {
      switch (_type) {
        case OrderType.dineIn:
          return pick(bangla, 'Pay at the table', 'টেবিলে পেমেন্ট করব');
        case OrderType.takeaway:
          return pick(bangla, 'Pay at pickup', 'নেওয়ার সময় পেমেন্ট করব');
        case OrderType.delivery:
          return pick(bangla, 'Cash on delivery', 'ক্যাশ অন ডেলিভারি');
      }
    }

    return CheckoutSection(
      title: pick(bangla, 'Payment', 'পেমেন্ট'),
      child: Column(
        children: [
          if (!cashOk && !onlineOk)
            Text(
              blockerText('payment_unavailable', bangla: bangla),
              style: menu.text(13, color: menu.palette.closed),
            ),
          if (cashOk) ...[
            ChoiceTile(
              selected: _payment == 'cash',
              onTap: _placing ? null : () => setState(() => _payment = 'cash'),
              icon: Icons.payments_outlined,
              title: cashTitle(),
            ),
            const SizedBox(height: 8),
          ],
          if (onlineOk) ...[
            ChoiceTile(
              selected: _payment == 'online',
              onTap: _placing ? null : () => setState(() => _payment = 'online'),
              icon: Icons.credit_card_outlined,
              title: pick(bangla, 'Pay online', 'অনলাইনে পেমেন্ট'),
              subtitle: advance > 0
                  ? pick(bangla, 'Card, mobile wallet or bank. Pay in full or an advance of $advance%.',
                      'কার্ড, মোবাইল ওয়ালেট বা ব্যাংক। পুরোটা বা $advance% অগ্রিম দিতে পারবেন।')
                  : pick(bangla, 'Card, mobile wallet or bank.', 'কার্ড, মোবাইল ওয়ালেট বা ব্যাংক।'),
            ),
            if (!cashOk && _quote?.onlineRequired == true) ...[
              const SizedBox(height: 6),
              Text(
                blockerText('online_required', bangla: bangla),
                style: menu.text(12, color: menu.palette.muted),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _savingsSection(MenuLook menu) {
    return CheckoutSection(
      title: pick(menu.bangla, 'Savings', 'সাশ্রয়'),
      child: CheckoutSavings(
        quote: _quote,
        appliedCode: _promo,
        redeem: _redeem,
        busy: _quoting,
        onApplyCode: _applyCode,
        onRemoveCode: _removeCode,
        onRedeem: _setRedeem,
      ),
    );
  }

  Widget _summarySection(MenuLook menu) {
    final bangla = menu.bangla;
    final cart = _session.cart;
    final quote = _quote;
    String money(num v) => formatMoney(v, currency: menu.currency, bangla: bangla);

    final lines = <Widget>[];
    for (var i = 0; i < cart.lines.length; i++) {
      final line = cart.lines[i];
      final priced = quote != null && i < quote.lines.length ? quote.lines[i] : null;
      final total = priced?.lineTotal ?? line.estimatedTotal;
      final issue = _issueFor(i);
      final qty = bangla ? toBanglaDigits('${line.quantity}') : '${line.quantity}';
      lines.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    '$qty x ${cartLineName(line, bangla: bangla)}',
                    style: menu.text(14, height: 1.35),
                  ),
                ),
                const SizedBox(width: 12),
                Text(money(total), style: withTabularFigures(menu.text(14, weight: FontWeight.w600))),
              ],
            ),
            if (issue != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        issueText(issue.code, bangla: bangla),
                        style: menu.text(12.5, weight: FontWeight.w600, color: menu.palette.closed),
                      ),
                    ),
                    TextButton(
                      onPressed: () => cart.remove(line.id),
                      style: TextButton.styleFrom(
                        foregroundColor: menu.palette.closed,
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        pick(bangla, 'Remove', 'সরান'),
                        style: menu.text(12.5, weight: FontWeight.w800, color: menu.palette.closed),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ));
    }

    final removable = [
      for (final issue in _issues)
        if (issueMeansRemove(issue.code) && issue.line >= 0 && issue.line < cart.lines.length)
          cart.lines[issue.line].id,
    ];

    return CheckoutSection(
      title: pick(bangla, 'Order summary', 'অর্ডারের সারসংক্ষেপ'),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
        decoration: BoxDecoration(
          color: menu.palette.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...lines,
            if (removable.length > 1 || (removable.length == 1 && cart.lines.length > 1))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () => cart.removeMany(removable),
                  style: TextButton.styleFrom(
                    foregroundColor: menu.palette.closed,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  child: Text(
                    pick(bangla, 'Remove unavailable items', 'পাওয়া যায় না এমন আইটেম সরান'),
                    style: menu.text(13, weight: FontWeight.w800, color: menu.palette.closed),
                  ),
                ),
              ),
            Divider(height: 18, color: menu.palette.line),
            if (quote == null && !_quoteFailed)
              Text(
                pick(bangla, 'Calculating the total...', 'মোট হিসাব করা হচ্ছে...'),
                style: menu.text(13, color: menu.palette.muted),
              )
            else if (quote == null && _quoteFailed)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      pick(bangla, 'Could not calculate the total.', 'মোট হিসাব করা যায়নি।'),
                      style: menu.text(13, color: menu.palette.closed),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _requote(immediate: true),
                    child: Text(pick(bangla, 'Try again', 'আবার চেষ্টা করুন'),
                        style: menu.text(13, weight: FontWeight.w800, color: menu.accent)),
                  ),
                ],
              )
            else ...[
              SummaryRow(label: pick(bangla, 'Subtotal', 'সাবটোটাল'), value: money(quote!.subtotal)),
              if (quote.itemSavings > 0)
                SummaryRow(
                  label: pick(bangla, 'Offer savings', 'অফারে সাশ্রয়'),
                  value: '- ${money(quote.itemSavings)}',
                  positive: true,
                ),
              for (final row in discountRows(quote, bangla: bangla))
                SummaryRow(label: row.label, value: '- ${money(row.amount)}', positive: true),
              if (quote.hasService)
                SummaryRow(
                  label: pick(bangla, 'Service charge', 'সার্ভিস চার্জ'),
                  value: money(quote.serviceCharge),
                ),
              if (quote.hasTax)
                SummaryRow(
                  label: quote.taxIncluded
                      ? '${quote.taxLabel ?? pick(bangla, 'Tax', 'ট্যাক্স')} ${pick(bangla, '(included)', '(অন্তর্ভুক্ত)')}'
                      : (quote.taxLabel ?? pick(bangla, 'Tax', 'ট্যাক্স')),
                  value: money(quote.taxTotal),
                  muted: quote.taxIncluded,
                ),
              if (_type == OrderType.delivery)
                SummaryRow(
                  label: pick(bangla, 'Delivery', 'ডেলিভারি'),
                  value: quote.deliveryCharge <= 0
                      ? pick(bangla, 'Free', 'ফ্রি')
                      : money(quote.deliveryCharge),
                ),
              Divider(height: 14, color: menu.palette.line),
              SummaryRow(label: pick(bangla, 'Total', 'মোট'), value: money(quote.total), strong: true),
              if (_quoting)
                Text(
                  pick(bangla, 'Updating prices...', 'দাম হালনাগাদ হচ্ছে...'),
                  style: menu.text(12, color: menu.palette.muted),
                ),
              if (quote.etaMin > 0 && !_later)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _type == OrderType.delivery
                        ? pick(bangla, 'Delivered in about ${formatMinutes(quote.etaMin)}',
                            'প্রায় ${formatMinutes(quote.etaMin, bangla: true)} এর মধ্যে পৌঁছাবে')
                        : pick(bangla, 'Ready in about ${formatMinutes(quote.etaMin)}',
                            'প্রায় ${formatMinutes(quote.etaMin, bangla: true)} এর মধ্যে তৈরি'),
                    style: menu.text(12.5, color: menu.palette.muted),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _footer(MenuLook menu, List<String> messages) {
    final bangla = menu.bangla;
    final total = _quote?.total ?? _session.cart.estimate;
    final money = formatMoney(total, currency: menu.currency, bangla: bangla);
    final online = _payment == 'online';
    final label = _placing
        ? pick(bangla, 'Placing your order...', 'অর্ডার দেওয়া হচ্ছে...')
        : (online
            ? pick(bangla, 'Place order and pay', 'অর্ডার দিন ও পেমেন্ট করুন')
            : pick(bangla, 'Place order', 'অর্ডার দিন'));

    return Container(
      decoration: BoxDecoration(
        color: menu.palette.paper,
        border: Border(top: BorderSide(color: menu.palette.line)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (messages.isNotEmpty) ...[
              CheckoutNotice(messages: messages),
              const SizedBox(height: 10),
            ],
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: _placing || _session.cart.isEmpty ? null : _place,
                style: FilledButton.styleFrom(
                  backgroundColor: menu.brand,
                  foregroundColor: menu.onBrand,
                  disabledBackgroundColor: menu.brand.withValues(alpha: 0.5),
                  disabledForegroundColor: menu.onBrand.withValues(alpha: 0.85),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_placing) ...[
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.4, color: menu.onBrand),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        overflow: TextOverflow.ellipsis,
                        style: menu.text(15.5, weight: FontWeight.w800, color: menu.onBrand),
                      ),
                    ),
                    if (!_placing) ...[
                      const SizedBox(width: 10),
                      Text(
                        money,
                        style: withTabularFigures(menu.text(15.5, weight: FontWeight.w800, color: menu.onBrand)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RememberRow extends StatelessWidget {
  const _RememberRow({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                activeColor: menu.brand,
                checkColor: menu.onBrand,
                side: BorderSide(color: menu.palette.muted),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                pick(bangla, 'Remember my details on this device', 'এই ডিভাইসে আমার তথ্য মনে রাখুন'),
                style: menu.text(13.5, color: menu.palette.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
