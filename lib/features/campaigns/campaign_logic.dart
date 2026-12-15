/// Pure logic of the campaign screens: the kinds of automation, the text of a
/// message (placeholders and SMS length), the status of a campaign and what can
/// be done with it, and the draft of a campaign.
library;

import '../segments/segment_logic.dart' show formatShortDate;
import 'campaign_models.dart';

/// The placeholders a message may use. The database fills in name, restaurant
/// and code when it queues the message; the link is added when it is sent.
const List<String> campaignPlaceholders = ['name', 'restaurant', 'code', 'link'];

/// The line every message ends with. Mirrors `supabase/functions/_shared/messages.ts`.
const String optOutLineEn = 'To stop offers, change it in your account.';
const String optOutLineBn = 'অফার বন্ধ করতে আপনার অ্যাকাউন্টে গিয়ে পরিবর্তন করুন।';

/// An address of the right length for the SMS estimate: the menu link of a restaurant.
const String sampleMenuLink = 'https://menu.example.com/m/your-restaurant';

/// How an automation is timed.
enum TriggerUnit { hours, days }

/// A kind of automation and what the screens say about it.
class AutomationKind {
  const AutomationKind({
    required this.key,
    required this.label,
    required this.hint,
    required this.unit,
    required this.defaultValue,
    required this.whenLabel,
    required this.bodyEn,
    required this.bodyBn,
  });

  final String key;
  final String label;
  final String hint;
  final TriggerUnit unit;
  final int defaultValue;

  /// The label of the field that sets the time, such as "Hours after the first order".
  final String whenLabel;

  /// A starting text, so a new automation is never empty.
  final String bodyEn;
  final String bodyBn;
}

const List<AutomationKind> automationKinds = [
  AutomationKind(
    key: 'welcome',
    label: 'Welcome',
    hint: 'Thanks a customer once, some hours after their first order.',
    unit: TriggerUnit.hours,
    defaultValue: 24,
    whenLabel: 'Hours after the first order',
    bodyEn: 'Hi {name}, welcome to {restaurant}. Thank you for your first order. {link}',
    bodyBn: 'হ্যালো {name}, {restaurant}-এ স্বাগতম। প্রথম অর্ডারের জন্য ধন্যবাদ। {link}',
  ),
  AutomationKind(
    key: 'thank_you',
    label: 'Thank you',
    hint: 'Thanks a customer after every order.',
    unit: TriggerUnit.hours,
    defaultValue: 2,
    whenLabel: 'Hours after each order',
    bodyEn: 'Hi {name}, thank you for ordering from {restaurant}. We hope you enjoyed it. {link}',
    bodyBn: 'হ্যালো {name}, {restaurant}-এ অর্ডার করার জন্য ধন্যবাদ। আশা করি ভালো লেগেছে। {link}',
  ),
  AutomationKind(
    key: 'win_back',
    label: 'Win back',
    hint: 'Reaches a customer who has not ordered for a while.',
    unit: TriggerUnit.days,
    defaultValue: 45,
    whenLabel: 'Days since the last order',
    bodyEn: 'Hi {name}, we miss you at {restaurant}. Come back and order again. {link}',
    bodyBn: 'হ্যালো {name}, {restaurant}-এ আপনাকে মিস করছি। আবার অর্ডার করুন। {link}',
  ),
  AutomationKind(
    key: 'birthday',
    label: 'Birthday',
    hint: 'Wishes a customer on their birthday, or some days before.',
    unit: TriggerUnit.days,
    defaultValue: 0,
    whenLabel: 'Days before the birthday',
    bodyEn: 'Happy birthday {name}. {restaurant} has a treat for you. {link}',
    bodyBn: 'শুভ জন্মদিন {name}। {restaurant} থেকে আপনার জন্য একটি উপহার। {link}',
  ),
];

AutomationKind? automationKind(String? key) {
  for (final k in automationKinds) {
    if (k.key == key) return k;
  }
  return null;
}

/// "24 hours after the first order", "45 days since the last order", "On the birthday".
String triggerText(String? automation, int? value) {
  final v = value ?? automationKind(automation)?.defaultValue ?? 0;
  switch (automation) {
    case 'welcome':
      return v == 0 ? 'Right after the first order' : '${_unit(v, 'hour')} after the first order';
    case 'thank_you':
      return v == 0 ? 'Right after each order' : '${_unit(v, 'hour')} after each order';
    case 'win_back':
      return '${_unit(v, 'day')} after the last order';
    case 'birthday':
      return v == 0 ? 'On the birthday' : '${_unit(v, 'day')} before the birthday';
  }
  return 'When due';
}

String _unit(int n, String word) => n == 1 ? '1 $word' : '$n ${word}s';

// ---------------------------------------------------------------------------
// Message text
// ---------------------------------------------------------------------------

final RegExp _placeholder = RegExp(r'\{([^{}]*)\}');

/// The placeholders written in [text], in order, without the braces.
List<String> placeholdersIn(String text) => [for (final m in _placeholder.allMatches(text)) m.group(1) ?? ''];

/// The placeholders in [text] that the system does not know (for example a typo like `{nmae}`).
List<String> unknownPlaceholders(String text) => [
      for (final p in placeholdersIn(text))
        if (!campaignPlaceholders.contains(p)) p,
    ];

/// [text] with the placeholders filled in, the way the database does it (the link stays
/// as it is when [link] is null).
String renderMessageText(
  String text, {
  String? name,
  String? restaurant,
  String? code,
  String? link,
  bool bangla = false,
}) {
  final who = (name == null || name.trim().isEmpty) ? (bangla ? 'বন্ধু' : 'there') : name.trim();
  var out = text.replaceAll('{name}', who).replaceAll('{restaurant}', restaurant ?? '').replaceAll('{code}', code ?? '');
  if (link != null) out = out.replaceAll('{link}', link);
  return out;
}

const String _gsmBasic = '@£\$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ !"#¤%&\'()*+,-./0123456789:;<=>?¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà';
const String _gsmExtended = '^{}\\[~]|€\f';

/// The size of an SMS text: how many characters count, how many messages it takes,
/// and whether it needs the Unicode alphabet (Bangla does), which allows fewer characters.
class SmsInfo {
  const SmsInfo({required this.characters, required this.parts, required this.unicode, required this.perPart});

  /// Characters that count against the limit (an extended GSM character counts as 2).
  final int characters;
  final int parts;
  final bool unicode;

  /// How many characters one part holds.
  final int perPart;

  /// True when the text takes more than one message, which costs more to send.
  bool get isLong => parts > 1;

  /// Characters left in the part that is being filled.
  int get remaining => parts == 0 ? perPart : (parts * perPart) - characters;
}

/// The length of an SMS text. A message in plain English letters holds 160 characters
/// (153 in each part of a longer one); with Bangla or any other non-Latin character it
/// holds 70 (67 per part).
SmsInfo smsInfo(String text) {
  var gsm = true;
  var gsmLength = 0;
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    if (_gsmBasic.contains(ch)) {
      gsmLength += 1;
    } else if (_gsmExtended.contains(ch)) {
      gsmLength += 2;
    } else {
      gsm = false;
      break;
    }
  }
  if (gsm) {
    final parts = gsmLength == 0 ? 0 : (gsmLength <= 160 ? 1 : (gsmLength / 153).ceil());
    return SmsInfo(characters: gsmLength, parts: parts, unicode: false, perPart: parts <= 1 ? 160 : 153);
  }
  // UCS-2: every UTF-16 unit counts, so a character outside the basic plane counts twice.
  final length = text.length;
  final parts = length <= 70 ? 1 : (length / 67).ceil();
  return SmsInfo(characters: length, parts: parts, unicode: true, perPart: parts <= 1 ? 70 : 67);
}

/// The size of the SMS a customer would get for [body]: the text with sample values filled
/// in, the restaurant name in front when the text does not name it, and the line about
/// stopping offers at the end.
SmsInfo smsEstimate(String body, {required String restaurant, String? code, bool bangla = false}) {
  final filled = renderMessageText(body, name: 'Customer', restaurant: restaurant, code: code ?? 'WELCOME10', link: sampleMenuLink, bangla: bangla).trim();
  final prefix = filled.contains(restaurant) ? '' : '$restaurant: ';
  final optOut = bangla ? optOutLineBn : optOutLineEn;
  return smsInfo('$prefix$filled $optOut');
}

/// "142 characters, 1 message" or "210 characters, 2 messages (Bangla text holds fewer characters)".
String smsInfoText(SmsInfo info) {
  final messages = info.parts == 1 ? '1 message' : '${info.parts} messages';
  final base = '${info.characters} characters, $messages';
  return info.unicode ? '$base. Bangla text holds fewer characters.' : base;
}

// ---------------------------------------------------------------------------
// Status
// ---------------------------------------------------------------------------

String campaignStatusLabel(String status, {bool automation = false}) {
  switch (status) {
    case 'draft':
      return 'Draft';
    case 'scheduled':
      return 'Scheduled';
    case 'active':
      return 'Running';
    case 'paused':
      return 'Paused';
    case 'completed':
      return 'Sent';
    case 'cancelled':
      return 'Cancelled';
  }
  return status;
}

/// neutral, info, success, warning or danger (the screens map it to a PillTone).
String campaignStatusTone(String status) {
  switch (status) {
    case 'scheduled':
      return 'info';
    case 'active':
    case 'completed':
      return 'success';
    case 'paused':
      return 'warning';
    case 'cancelled':
      return 'danger';
  }
  return 'neutral';
}

String messageStatusLabel(String status) {
  switch (status) {
    case 'sent':
      return 'Sent';
    case 'failed':
      return 'Failed';
  }
  return 'Waiting';
}

String messageStatusTone(String status) {
  switch (status) {
    case 'sent':
      return 'success';
    case 'failed':
      return 'danger';
  }
  return 'neutral';
}

/// What can be done with a campaign now.
class CampaignActions {
  const CampaignActions({
    this.edit = false,
    this.launch = false,
    this.sendNow = false,
    this.backToDraft = false,
    this.pause = false,
    this.resume = false,
    this.cancel = false,
    this.delete = false,
  });

  final bool edit;
  final bool launch;
  final bool sendNow;
  final bool backToDraft;
  final bool pause;
  final bool resume;
  final bool cancel;
  final bool delete;
}

/// The actions the database allows for [c] (see `set_campaign_status`). A campaign that is running
/// or finished cannot be edited; pause or copy it instead.
CampaignActions campaignActions(Campaign c) {
  switch (c.status) {
    case 'draft':
      return const CampaignActions(edit: true, launch: true, cancel: true, delete: true);
    case 'scheduled':
      return const CampaignActions(edit: true, sendNow: true, backToDraft: true, cancel: true);
    case 'active':
      return const CampaignActions(pause: true, cancel: true);
    case 'paused':
      return const CampaignActions(edit: true, resume: true, cancel: true);
    case 'cancelled':
      return const CampaignActions(delete: true);
  }
  return const CampaignActions();
}

/// The words on the launch button: a one-time campaign is scheduled, an automation is started.
String launchLabel(Campaign c) => c.isAutomation ? 'Start automation' : 'Schedule campaign';

String campaignKindLabel(Campaign c) {
  if (c.isAutomation) return automationKind(c.automation)?.label ?? 'Automation';
  return 'One time';
}

String channelLabel(String channel) => channel == 'email' ? 'Email' : 'SMS';

/// "21:00 to 09:00", or "No quiet hours" when both are the same.
String quietText(int from, int to) {
  if (from == to) return 'No quiet hours';
  String h(int v) => '${v.toString().padLeft(2, '0')}:00';
  return '${h(from)} to ${h(to)}';
}

/// One line about the campaign for the list: its kind, audience and timing.
String campaignSubtitle(Campaign c, {String Function(DateTime)? when}) {
  final parts = <String>[campaignKindLabel(c), channelLabel(c.channel)];
  if (c.isAutomation) {
    parts.add(triggerText(c.automation, c.triggerValue));
  } else if (c.status == 'scheduled' && c.sendAt != null && when != null) {
    parts.add('Sends ${when(c.sendAt!)}');
  }
  return parts.join('. ');
}

/// A share as a whole percent, "0%" when the base is zero.
String percentText(int part, int whole) {
  if (whole <= 0) return '0%';
  return '${((part * 100) / whole).round()}%';
}

// ---------------------------------------------------------------------------
// Draft
// ---------------------------------------------------------------------------

/// What the screens edit before saving a campaign. Mirrors the checks of `save_campaign`.
class CampaignDraft {
  const CampaignDraft({
    this.id,
    this.name = '',
    this.kind = 'one_time',
    this.automation,
    this.triggerValue,
    this.segmentId,
    this.presetKey,
    this.channel = 'sms',
    this.subjectEn = '',
    this.subjectBn = '',
    this.bodyEn = '',
    this.bodyBn = '',
    this.promoId,
    this.sendAt,
    this.cooldownDays = 14,
    this.perRunLimit = 500,
    this.quietFrom = 21,
    this.quietTo = 9,
  });

  final String? id;
  final String name;
  final String kind;
  final String? automation;
  final int? triggerValue;
  final String? segmentId;
  final String? presetKey;
  final String channel;
  final String subjectEn;
  final String subjectBn;
  final String bodyEn;
  final String bodyBn;
  final String? promoId;
  final DateTime? sendAt;
  final int cooldownDays;
  final int perRunLimit;
  final int quietFrom;
  final int quietTo;

  bool get isAutomation => kind == 'automation';

  factory CampaignDraft.from(Campaign c) => CampaignDraft(
        id: c.id,
        name: c.name,
        kind: c.kind,
        automation: c.automation,
        triggerValue: c.triggerValue,
        segmentId: c.segmentId,
        presetKey: c.presetKey,
        channel: c.channel,
        subjectEn: c.subjectEn ?? '',
        subjectBn: c.subjectBn ?? '',
        bodyEn: c.bodyEn ?? '',
        bodyBn: c.bodyBn ?? '',
        promoId: c.promoId,
        sendAt: c.sendAt,
        cooldownDays: c.cooldownDays,
        perRunLimit: c.perRunLimit,
        quietFrom: c.quietFrom,
        quietTo: c.quietTo,
      );

  /// A new automation of [key], with its usual timing and a starting text.
  factory CampaignDraft.automationOf(String key) {
    final kind = automationKind(key);
    return CampaignDraft(
      name: kind?.label ?? '',
      kind: 'automation',
      automation: key,
      triggerValue: kind?.defaultValue,
      bodyEn: kind?.bodyEn ?? '',
      bodyBn: kind?.bodyBn ?? '',
    );
  }

  static const Object _keep = Object();

  CampaignDraft copyWith({
    String? name,
    String? kind,
    Object? automation = _keep,
    Object? triggerValue = _keep,
    Object? segmentId = _keep,
    Object? presetKey = _keep,
    String? channel,
    String? subjectEn,
    String? subjectBn,
    String? bodyEn,
    String? bodyBn,
    Object? promoId = _keep,
    Object? sendAt = _keep,
    int? cooldownDays,
    int? perRunLimit,
    int? quietFrom,
    int? quietTo,
  }) =>
      CampaignDraft(
        id: id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        automation: identical(automation, _keep) ? this.automation : automation as String?,
        triggerValue: identical(triggerValue, _keep) ? this.triggerValue : triggerValue as int?,
        segmentId: identical(segmentId, _keep) ? this.segmentId : segmentId as String?,
        presetKey: identical(presetKey, _keep) ? this.presetKey : presetKey as String?,
        channel: channel ?? this.channel,
        subjectEn: subjectEn ?? this.subjectEn,
        subjectBn: subjectBn ?? this.subjectBn,
        bodyEn: bodyEn ?? this.bodyEn,
        bodyBn: bodyBn ?? this.bodyBn,
        promoId: identical(promoId, _keep) ? this.promoId : promoId as String?,
        sendAt: identical(sendAt, _keep) ? this.sendAt : sendAt as DateTime?,
        cooldownDays: cooldownDays ?? this.cooldownDays,
        perRunLimit: perRunLimit ?? this.perRunLimit,
        quietFrom: quietFrom ?? this.quietFrom,
        quietTo: quietTo ?? this.quietTo,
      );

  /// Field name to message. Empty when the draft can be saved. [promoHasCode] is false when the
  /// chosen offer has no code (the message then cannot use `{code}`).
  Map<String, String> validate() {
    final problems = <String, String>{};
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      problems['name'] = 'Give the campaign a name.';
    } else if (trimmed.length > 80) {
      problems['name'] = 'Use 80 characters or fewer for the name.';
    }
    if (isAutomation) {
      final kindInfo = automationKind(automation);
      if (kindInfo == null) {
        problems['automation'] = 'Choose which automation this is.';
      } else {
        final v = triggerValue;
        if (v == null || v < 0 || v > 365) {
          problems['trigger'] = 'Set the time between 0 and 365.';
        } else if (automation == 'win_back' && v < 1) {
          problems['trigger'] = 'A win back message needs at least 1 day since the last order.';
        }
      }
    } else if (segmentId == null && presetKey == null) {
      problems['audience'] = 'Choose who receives this campaign.';
    }
    final be = bodyEn.trim();
    final bb = bodyBn.trim();
    if (be.isEmpty && bb.isEmpty) problems['body'] = 'Write the message in English or Bangla.';
    if (be.length > 600 || bb.length > 600) problems['body'] = 'Use 600 characters or fewer for each message.';
    if (channel == 'email' && subjectEn.trim().isEmpty && subjectBn.trim().isEmpty) problems['subject'] = 'An email needs a subject.';
    if (subjectEn.trim().length > 120 || subjectBn.trim().length > 120) problems['subject'] = 'Use 120 characters or fewer for the subject.';
    final all = '$be $bb ${subjectEn.trim()} ${subjectBn.trim()}';
    final unknown = unknownPlaceholders(all);
    if (unknown.isNotEmpty) {
      problems['body'] = '{${unknown.first}} is not a known placeholder. Use {name}, {restaurant}, {code} or {link}.';
    } else if (placeholdersIn(all).contains('code') && promoId == null) {
      problems['promo'] = 'The message uses {code}. Choose an offer with a code.';
    }
    if (cooldownDays < 0 || cooldownDays > 365) problems['cooldown'] = 'Cooldown must be 0 to 365 days.';
    if (perRunLimit < 1 || perRunLimit > 5000) problems['limit'] = 'Messages per run must be 1 to 5000.';
    if (quietFrom < 0 || quietFrom > 23 || quietTo < 0 || quietTo > 23) problems['quiet'] = 'Quiet hours must be between 0 and 23.';
    return problems;
  }

  /// Parameters for `save_campaign`.
  Map<String, dynamic> rpcParams(String businessId) {
    String? text(String v) => v.trim().isEmpty ? null : v.trim();
    return {
      'p_business_id': businessId,
      'p_name': name.trim(),
      'p_kind': kind,
      'p_channel': channel,
      'p_automation': isAutomation ? automation : null,
      'p_trigger_value': isAutomation ? triggerValue : null,
      'p_segment_id': segmentId,
      'p_preset_key': segmentId == null ? presetKey : null,
      'p_subject_en': text(subjectEn),
      'p_subject_bn': text(subjectBn),
      'p_body_en': text(bodyEn),
      'p_body_bn': text(bodyBn),
      'p_promo_id': promoId,
      'p_send_at': sendAt?.toUtc().toIso8601String(),
      'p_cooldown_days': cooldownDays,
      'p_per_run_limit': perRunLimit,
      'p_quiet_from': quietFrom,
      'p_quiet_to': quietTo,
      'p_campaign_id': id,
    };
  }
}

/// "11 Dec 2026, 14:30" in the time zone of the device. An empty text for null.
String formatDateTime(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '${formatShortDate(local)}, $hh:$mm';
}

/// The hour list for the quiet hours fields: "00:00" to "23:00".
List<int> get hoursOfDay => List<int>.generate(24, (i) => i);

String hourLabel(int hour) => '${hour.toString().padLeft(2, '0')}:00';

/// What the campaign page tells the person about the audience of a campaign now, one sentence
/// for each group that is left out.
List<String> audienceNotes(CampaignPreview p, {required bool email}) {
  final notes = <String>[];
  if (p.notConsented > 0) {
    notes.add('${p.notConsented} ${p.notConsented == 1 ? 'customer has' : 'customers have'} not agreed to offers and will not be messaged.');
  }
  if (email && p.noEmail > 0) {
    notes.add('${p.noEmail} ${p.noEmail == 1 ? 'customer has' : 'customers have'} no email address.');
  }
  if (p.inCooldown > 0) {
    notes.add('${p.inCooldown} ${p.inCooldown == 1 ? 'customer was' : 'customers were'} messaged recently and ${p.inCooldown == 1 ? 'is' : 'are'} waiting out the cooldown.');
  }
  return notes;
}
