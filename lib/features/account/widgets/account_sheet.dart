import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ordering/order_labels.dart';
import '../../ordering/ordering_session.dart';
import '../../ordering/widgets/checkout_parts.dart';
import '../../public_menu/public_menu_models.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../../public_menu/widgets/menu_sheet.dart';
import '../account_logic.dart';
import '../account_models.dart';
import '../account_providers.dart';
import '../account_repository.dart';
import '../customer_token.dart';
import 'account_views.dart';

/// The customer account inside the menu. Signed out it asks for a mobile
/// number and the code sent to it; signed in it shows points, orders, saved
/// dishes and addresses, and the profile.
class AccountSheet extends ConsumerStatefulWidget {
  const AccountSheet({
    super.key,
    required this.data,
    required this.onClose,
    required this.onReordered,
    required this.onOpenItem,
    this.ordering,
  });

  final PublicMenuData data;
  final OrderingSession? ordering;
  final VoidCallback onClose;

  /// Called when a saved dish is tapped, to show it on the menu.
  final ValueChanged<PublicItem> onOpenItem;

  /// Called after an earlier order was put back in the cart.
  final VoidCallback onReordered;

  @override
  ConsumerState<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends ConsumerState<AccountSheet> {
  AccountTab _tab = AccountTab.overview;

  String get _businessId => widget.data.business.id;

  Future<void> _signOut(String token) async {
    final businessId = _businessId;
    ref.read(customerTokenProvider(businessId).notifier).set(null);
    await CustomerTokenStore.write(businessId, null);
    try {
      await ref.read(accountRepositoryProvider).signOut(businessId, token);
    } catch (_) {
      // The token is already forgotten on this device.
    }
    ref.invalidate(customerAccountProvider(businessId));
    ref.invalidate(customerOrdersProvider(businessId));
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final businessId = _businessId;
    final session = ref.watch(customerSessionProvider(businessId));
    final token = ref.watch(customerTokenProvider(businessId));

    Widget body;
    if (session.isLoading && token == null) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (token == null) {
      body = SignInView(data: widget.data);
    } else {
      body = SignedInView(
        data: widget.data,
        token: token,
        ordering: widget.ordering,
        tab: _tab,
        onTab: (tab) => setState(() => _tab = tab),
        onSignOut: () => _signOut(token),
        onReordered: widget.onReordered,
        onOpenItem: widget.onOpenItem,
      );
    }

    return MenuSheetFrame(
      title: pick(bangla, 'Your account', 'আপনার অ্যাকাউন্ট'),
      onClose: widget.onClose,
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: body,
      ),
    );
  }
}

/// Phone number, then the six digit code, then signed in.
class SignInView extends ConsumerStatefulWidget {
  const SignInView({super.key, required this.data});

  final PublicMenuData data;

  @override
  ConsumerState<SignInView> createState() => _SignInViewState();
}

class _SignInViewState extends ConsumerState<SignInView> {
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _name = TextEditingController();
  bool _consent = false;
  bool _codeSent = false;
  bool _busy = false;
  String? _error;
  int _resendLeft = 0;
  Timer? _timer;

  String get _businessId => widget.data.business.id;

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    setState(() => _resendLeft = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _resendLeft = _resendLeft > 0 ? _resendLeft - 1 : 0);
      if (_resendLeft <= 0) timer.cancel();
    });
  }

  Future<void> _sendCode() async {
    final bangla = context.menu.bangla;
    final phone = signInPhone(_phone.text);
    if (phone == null) {
      setState(() => _error = accountErrorText('phone_invalid', bangla: bangla));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(accountRepositoryProvider)
          .requestCode(_businessId, phone, language: bangla ? 'bn' : 'en');
      if (!mounted) return;
      if (result.ok) {
        setState(() {
          _codeSent = true;
          _busy = false;
        });
        _startCountdown(result.resendAfterSec);
      } else {
        setState(() {
          _busy = false;
          _error = accountErrorText(result.error, bangla: bangla, retryAfterSec: result.retryAfterSec);
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(null, bangla: bangla);
      });
    }
  }

  Future<void> _verify() async {
    final bangla = context.menu.bangla;
    final phone = signInPhone(_phone.text);
    if (phone == null) {
      setState(() => _error = accountErrorText('phone_invalid', bangla: bangla));
      return;
    }
    if (!isCompleteCode(_code.text)) {
      setState(() => _error = accountErrorText('invalid_code', bangla: bangla));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final name = _name.text.trim();
      final result = await ref.read(accountRepositoryProvider).verifyCode(
            _businessId,
            phone,
            cleanCode(_code.text),
            name: name.isEmpty ? null : name,
            marketingConsent: _consent,
          );
      if (!mounted) return;
      final token = result.token;
      if (result.ok && token != null && token.isNotEmpty) {
        await CustomerTokenStore.write(_businessId, token);
        ref.read(customerTokenProvider(_businessId).notifier).set(token);
        ref.invalidate(customerAccountProvider(_businessId));
        ref.invalidate(customerOrdersProvider(_businessId));
      } else {
        setState(() {
          _busy = false;
          _error = accountErrorText(result.error, bangla: bangla);
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(null, bangla: bangla);
      });
    }
  }

  void _changeNumber() {
    _timer?.cancel();
    setState(() {
      _codeSent = false;
      _code.clear();
      _error = null;
      _resendLeft = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          pick(bangla, 'Sign in with your mobile number', 'মোবাইল নম্বর দিয়ে সাইন ইন করুন'),
          style: menu.text(18, weight: FontWeight.w800, height: 1.3),
        ),
        const SizedBox(height: 6),
        Text(
          pick(
            bangla,
            'Earn points, see your past orders, save favourite dishes and addresses. No password needed.',
            'পয়েন্ট জমান, আগের অর্ডার দেখুন, প্রিয় খাবার ও ঠিকানা সংরক্ষণ করুন। কোনো পাসওয়ার্ড লাগবে না।',
          ),
          style: menu.text(13.5, color: menu.palette.muted, height: 1.45),
        ),
        const SizedBox(height: 18),
        CheckoutField(
          label: pick(bangla, 'Mobile number', 'মোবাইল নম্বর'),
          hint: '01XXXXXXXXX',
          controller: _phone,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9০-৯+\-\s]'))],
          textInputAction: _codeSent ? TextInputAction.next : TextInputAction.done,
          onChanged: (_) {
            if (_codeSent) _changeNumber();
          },
        ),
        if (_codeSent) ...[
          const SizedBox(height: 14),
          CheckoutField(
            label: pick(bangla, 'Code from the SMS', 'এসএমএসে পাওয়া কোড'),
            hint: '000000',
            controller: _code,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            maxLength: kCodeLength,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9০-৯]'))],
          ),
          const SizedBox(height: 6),
          CheckoutField(
            label: pick(bangla, 'Your name', 'আপনার নাম'),
            controller: _name,
            optional: true,
            maxLength: 120,
            autofillHints: const [AutofillHints.name],
            textInputAction: TextInputAction.done,
          ),
          const SizedBox(height: 4),
          CheckboxListTile(
            value: _consent,
            onChanged: _busy ? null : (v) => setState(() => _consent = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: menu.accent,
            dense: true,
            title: Text(
              pick(
                bangla,
                'Send me offers and news from this restaurant',
                'এই রেস্টুরেন্টের অফার ও খবর আমাকে পাঠান',
              ),
              style: menu.text(13.5, height: 1.4),
            ),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 6),
          CheckoutNotice(messages: [_error!], caution: true),
        ],
        const SizedBox(height: 16),
        SizedBox(
          height: 50,
          child: FilledButton(
            onPressed: _busy ? null : (_codeSent ? _verify : _sendCode),
            style: FilledButton.styleFrom(
              backgroundColor: menu.brand,
              foregroundColor: menu.onBrand,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            child: _busy
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.4, color: menu.onBrand),
                  )
                : Text(
                    _codeSent ? pick(bangla, 'Sign in', 'সাইন ইন') : pick(bangla, 'Send code', 'কোড পাঠান'),
                    style: menu.text(15, weight: FontWeight.w800, color: menu.onBrand),
                  ),
          ),
        ),
        if (_codeSent) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: _busy ? null : _changeNumber,
                child: Text(
                  pick(bangla, 'Change number', 'নম্বর বদলান'),
                  style: menu.text(13.5, weight: FontWeight.w700, color: menu.accent),
                ),
              ),
              TextButton(
                onPressed: _busy || _resendLeft > 0 ? null : _sendCode,
                child: Text(
                  resendText(_resendLeft, bangla: bangla),
                  style: menu.text(
                    13.5,
                    weight: FontWeight.w700,
                    color: _resendLeft > 0 ? menu.palette.muted : menu.accent,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
