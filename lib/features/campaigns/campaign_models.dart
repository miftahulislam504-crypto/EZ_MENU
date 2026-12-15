import '../../core/utils/json_utils.dart';
import '../segments/segment_models.dart' show segmentErrorCode;

/// Models of the campaign screens. They read the JSON of the database functions
/// `list_campaigns`, `get_campaign`, `save_campaign`, `preview_campaign` and
/// `get_campaign_results`, and ignore rows that do not parse.

/// A one-time campaign or an automation, with its audience, text and status.
class Campaign {
  const Campaign({
    required this.id,
    required this.name,
    required this.kind,
    this.automation,
    this.triggerValue,
    this.segmentId,
    this.segmentName,
    this.presetKey,
    this.channel = 'sms',
    this.subjectEn,
    this.subjectBn,
    this.bodyEn,
    this.bodyBn,
    this.promoId,
    this.promoCode,
    this.promoActive,
    this.status = 'draft',
    this.sendAt,
    this.cooldownDays = 14,
    this.perRunLimit = 500,
    this.quietFrom = 21,
    this.quietTo = 9,
    this.lastRunAt,
    this.lastNote,
    this.createdAt,
    this.queued = 0,
    this.sent = 0,
    this.failed = 0,
  });

  final String id;
  final String name;

  /// `one_time` or `automation`.
  final String kind;

  /// `welcome`, `birthday`, `win_back` or `thank_you`; null for a one-time campaign.
  final String? automation;

  /// Hours (welcome, thank you) or days (win back, birthday) of an automation.
  final int? triggerValue;
  final String? segmentId;
  final String? segmentName;
  final String? presetKey;
  final String channel;
  final String? subjectEn;
  final String? subjectBn;
  final String? bodyEn;
  final String? bodyBn;
  final String? promoId;
  final String? promoCode;
  final bool? promoActive;
  final String status;
  final DateTime? sendAt;
  final int cooldownDays;
  final int perRunLimit;
  final int quietFrom;
  final int quietTo;
  final DateTime? lastRunAt;
  final String? lastNote;
  final DateTime? createdAt;
  final int queued;
  final int sent;
  final int failed;

  bool get isAutomation => kind == 'automation';
  int get messages => queued + sent + failed;

  static Campaign? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    final name = j.str('name');
    final kind = j.str('kind');
    if (id == null || name == null || kind == null) return null;
    return Campaign(
      id: id,
      name: name,
      kind: kind,
      automation: j.str('automation'),
      triggerValue: j.intOrNull('trigger_value'),
      segmentId: j.str('segment_id'),
      segmentName: j.str('segment_name'),
      presetKey: j.str('preset_key'),
      channel: j.str('channel') ?? 'sms',
      subjectEn: j.str('subject_en'),
      subjectBn: j.str('subject_bn'),
      bodyEn: j.str('body_en'),
      bodyBn: j.str('body_bn'),
      promoId: j.str('promo_id'),
      promoCode: j.str('promo_code'),
      promoActive: j['promo_active'] is bool ? j['promo_active'] as bool : null,
      status: j.str('status') ?? 'draft',
      sendAt: j.date('send_at'),
      cooldownDays: j.integer('cooldown_days', fallback: 14),
      perRunLimit: j.integer('per_run_limit', fallback: 500),
      quietFrom: j.integer('quiet_from', fallback: 21),
      quietTo: j.integer('quiet_to', fallback: 9),
      lastRunAt: j.date('last_run_at'),
      lastNote: j.str('last_note'),
      createdAt: j.date('created_at'),
      queued: j.integer('queued'),
      sent: j.integer('sent'),
      failed: j.integer('failed'),
    );
  }
}

/// The answer of `list_campaigns`.
class CampaignList {
  const CampaignList(this.campaigns);

  final List<Campaign> campaigns;

  static CampaignList? tryParse(Object? raw) {
    if (raw is! Map || segmentErrorCode(raw) != null) return null;
    final rows = Map<String, dynamic>.from(raw).mapList('campaigns');
    return CampaignList([for (final r in rows) ?Campaign.tryParse(r)]);
  }
}

/// A rendered example of the message.
class ExampleMessage {
  const ExampleMessage({this.subject, this.body});

  final String? subject;
  final String? body;

  static ExampleMessage tryParse(Object? raw) {
    if (raw is! Map) return const ExampleMessage();
    final j = Map<String, dynamic>.from(raw);
    return ExampleMessage(subject: j.str('subject'), body: j.str('body'));
  }
}

/// The answer of `preview_campaign`: who would get the campaign, who is left out and why.
class CampaignPreview {
  const CampaignPreview({
    required this.audienceKnown,
    required this.members,
    required this.consented,
    required this.notConsented,
    required this.noEmail,
    required this.inCooldown,
    required this.dueNow,
    required this.eligibleNow,
    required this.exampleEn,
    required this.exampleBn,
  });

  final bool audienceKnown;
  final int members;
  final int consented;
  final int notConsented;
  final int noEmail;
  final int inCooldown;
  final int dueNow;
  final int eligibleNow;
  final ExampleMessage exampleEn;
  final ExampleMessage exampleBn;

  static CampaignPreview? tryParse(Object? raw) {
    if (raw is! Map || segmentErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    return CampaignPreview(
      audienceKnown: j.boolean('audience_known'),
      members: j.integer('members'),
      consented: j.integer('consented'),
      notConsented: j.integer('not_consented'),
      noEmail: j.integer('no_email'),
      inCooldown: j.integer('in_cooldown'),
      dueNow: j.integer('due_now'),
      eligibleNow: j.integer('eligible_now'),
      exampleEn: ExampleMessage.tryParse(j['example_en']),
      exampleBn: ExampleMessage.tryParse(j['example_bn']),
    );
  }
}

/// One message in the results of a campaign.
class CampaignMessageRow {
  const CampaignMessageRow({
    required this.id,
    this.name,
    this.recipient,
    this.status = 'queued',
    this.error,
    this.createdAt,
    this.sentAt,
  });

  final String id;
  final String? name;
  final String? recipient;
  final String status;
  final String? error;
  final DateTime? createdAt;
  final DateTime? sentAt;

  static CampaignMessageRow? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return CampaignMessageRow(
      id: id,
      name: j.str('name'),
      recipient: j.str('recipient'),
      status: j.str('status') ?? 'queued',
      error: j.str('error'),
      createdAt: j.date('created_at'),
      sentAt: j.date('sent_at'),
    );
  }
}

/// The answer of `get_campaign_results`.
class CampaignResults {
  const CampaignResults({
    required this.campaign,
    required this.total,
    required this.queued,
    required this.sent,
    required this.failed,
    required this.customersOrdered,
    required this.ordersAfter,
    required this.revenueAfter,
    required this.ordersWithCode,
    required this.revenueWithCode,
    required this.windowDays,
    required this.recent,
  });

  final Campaign campaign;
  final int total;
  final int queued;
  final int sent;
  final int failed;
  final int customersOrdered;
  final int ordersAfter;
  final double revenueAfter;
  final int ordersWithCode;
  final double revenueWithCode;
  final int windowDays;
  final List<CampaignMessageRow> recent;

  static CampaignResults? tryParse(Object? raw) {
    if (raw is! Map || segmentErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    final campaign = Campaign.tryParse(j['campaign']);
    if (campaign == null) return null;
    return CampaignResults(
      campaign: campaign,
      total: j.integer('total'),
      queued: j.integer('queued'),
      sent: j.integer('sent'),
      failed: j.integer('failed'),
      customersOrdered: j.integer('customers_ordered'),
      ordersAfter: j.integer('orders_after'),
      revenueAfter: j.number('revenue_after'),
      ordersWithCode: j.integer('orders_with_code'),
      revenueWithCode: j.number('revenue_with_code'),
      windowDays: j.integer('window_days', fallback: 14),
      recent: [for (final r in j.mapList('recent')) ?CampaignMessageRow.tryParse(r)],
    );
  }
}
