import 'package:ez_menu/features/campaigns/campaign_models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> row([Map<String, Object?> extra = const {}]) => {
      'id': 'c1',
      'name': 'Welcome back offer',
      'kind': 'one_time',
      'channel': 'sms',
      'status': 'draft',
      ...extra,
    };

void main() {
  group('Campaign', () {
    test('a full row is read', () {
      final c = Campaign.tryParse(row({
        'automation': 'win_back',
        'trigger_value': 45,
        'segment_id': 's1',
        'segment_name': 'Regulars',
        'preset_key': null,
        'subject_en': 'Hello',
        'body_en': 'Hi {name}',
        'body_bn': 'হ্যালো {name}',
        'promo_id': 'p1',
        'promo_code': 'WELCOME10',
        'promo_active': true,
        'status': 'active',
        'send_at': '2026-12-12T04:00:00Z',
        'cooldown_days': 7,
        'per_run_limit': 100,
        'quiet_from': 22,
        'quiet_to': 8,
        'last_run_at': '2026-12-11T05:00:00Z',
        'last_note': '3 messages queued',
        'queued': 1,
        'sent': 5,
        'failed': 2,
      }))!;
      expect([c.id, c.name, c.kind, c.automation, c.triggerValue], ['c1', 'Welcome back offer', 'one_time', 'win_back', 45]);
      expect([c.segmentId, c.segmentName, c.promoCode, c.promoActive], ['s1', 'Regulars', 'WELCOME10', true]);
      expect([c.status, c.cooldownDays, c.perRunLimit, c.quietFrom, c.quietTo], ['active', 7, 100, 22, 8]);
      expect(c.sendAt, DateTime.utc(2026, 12, 12, 4));
      expect([c.queued, c.sent, c.failed, c.messages], [1, 5, 2, 8]);
      expect(c.bodyBn, 'হ্যালো {name}');
    });

    test('defaults match the database', () {
      final c = Campaign.tryParse({'id': 'c', 'name': 'n', 'kind': 'automation'})!;
      expect([c.channel, c.status, c.cooldownDays, c.perRunLimit, c.quietFrom, c.quietTo], ['sms', 'draft', 14, 500, 21, 9]);
      expect(c.isAutomation, isTrue);
      expect(c.promoActive, isNull);
    });

    test('rows without the basics are dropped', () {
      expect(Campaign.tryParse({'name': 'n', 'kind': 'one_time'}), isNull);
      expect(Campaign.tryParse({'id': 'c', 'kind': 'one_time'}), isNull);
      expect(Campaign.tryParse({'id': 'c', 'name': 'n'}), isNull);
      expect(Campaign.tryParse(null), isNull);
    });

    test('a list skips bad rows and refuses an error answer', () {
      final list = CampaignList.tryParse({
        'campaigns': [row(), {'id': 'x'}, 'nope'],
      })!;
      expect(list.campaigns.length, 1);
      expect(CampaignList.tryParse({'error': 'not_allowed'}), isNull);
      expect(CampaignList.tryParse([]), isNull);
    });
  });

  group('CampaignPreview', () {
    test('counts and examples are read', () {
      final p = CampaignPreview.tryParse({
        'audience_known': true,
        'members': 4,
        'consented': 3,
        'not_consented': 1,
        'no_email': 2,
        'in_cooldown': 1,
        'due_now': 4,
        'eligible_now': 2,
        'example_en': {'subject': 'S', 'body': 'Hi there'},
        'example_bn': {'body': 'হ্যালো'},
      })!;
      expect([p.audienceKnown, p.members, p.consented, p.notConsented, p.noEmail, p.inCooldown, p.dueNow, p.eligibleNow], [true, 4, 3, 1, 2, 1, 4, 2]);
      expect(p.exampleEn.subject, 'S');
      expect(p.exampleEn.body, 'Hi there');
      expect(p.exampleBn.subject, isNull);
    });

    test('missing examples do not break it and errors are refused', () {
      final p = CampaignPreview.tryParse({'members': 1})!;
      expect(p.exampleEn.body, isNull);
      expect(p.audienceKnown, isFalse);
      expect(CampaignPreview.tryParse({'error': 'not_allowed'}), isNull);
    });
  });

  group('CampaignResults', () {
    test('results are read with their messages', () {
      final r = CampaignResults.tryParse({
        'campaign': row(),
        'total': 4,
        'queued': 0,
        'sent': 3,
        'failed': 1,
        'customers_ordered': 2,
        'orders_after': 2,
        'revenue_after': 2000,
        'orders_with_code': 1,
        'revenue_with_code': '800.50',
        'window_days': 14,
        'recent': [
          {'id': 'm1', 'name': 'Hira', 'recipient': '01*******01', 'status': 'failed', 'error': 'Number unreachable', 'created_at': '2026-12-11T05:00:00Z'},
          {'name': 'no id'},
        ],
      })!;
      expect([r.total, r.sent, r.failed, r.customersOrdered, r.ordersAfter, r.revenueAfter, r.ordersWithCode, r.revenueWithCode, r.windowDays], [4, 3, 1, 2, 2, 2000, 1, 800.5, 14]);
      expect(r.recent.length, 1);
      expect(r.recent.single.error, 'Number unreachable');
      expect(r.campaign.id, 'c1');
    });

    test('an answer without a campaign or with an error is refused', () {
      expect(CampaignResults.tryParse({'total': 1}), isNull);
      expect(CampaignResults.tryParse({'error': 'not_allowed'}), isNull);
    });

    test('the window falls back to 14 days', () {
      expect(CampaignResults.tryParse({'campaign': row()})!.windowDays, 14);
    });
  });
}
