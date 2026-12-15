import 'package:ez_menu/features/campaigns/campaign_logic.dart';
import 'package:ez_menu/features/campaigns/campaign_models.dart';
import 'package:flutter_test/flutter_test.dart';

Campaign camp({String kind = 'one_time', String status = 'draft', String? automation, int? trigger}) =>
    Campaign(id: 'c', name: 'n', kind: kind, status: status, automation: automation, triggerValue: trigger);

CampaignDraft okDraft() => const CampaignDraft(name: 'Offer', presetKey: 'returning', bodyEn: 'Hi {name} from {restaurant}. {link}');

void main() {
  group('placeholders', () {
    test('placeholdersIn lists them in order', () {
      expect(placeholdersIn('Hi {name}, {restaurant} {code} {link} {name}'), ['name', 'restaurant', 'code', 'link', 'name']);
      expect(placeholdersIn('no placeholders'), isEmpty);
      expect(placeholdersIn('{}'), ['']);
    });

    test('unknownPlaceholders finds typos', () {
      expect(unknownPlaceholders('Hi {nmae}'), ['nmae']);
      expect(unknownPlaceholders('Hi {name} {link}'), isEmpty);
      expect(unknownPlaceholders('Hi {Name}'), ['Name']);
      expect(unknownPlaceholders('{}'), ['']);
    });

    test('the known list matches the database', () {
      expect(campaignPlaceholders, ['name', 'restaurant', 'code', 'link']);
    });

    test('renderMessageText fills the text like the database', () {
      expect(renderMessageText('Hi {name} at {restaurant} use {code} {link}', name: 'Rina', restaurant: 'Cafe', code: 'GO10'), 'Hi Rina at Cafe use GO10 {link}');
      expect(renderMessageText('Hi {name} {link}', name: 'Rina', link: 'https://x/m/c'), 'Hi Rina https://x/m/c');
      expect(renderMessageText('Hi {name}'), 'Hi there');
      expect(renderMessageText('Hi {name}', name: '  ', bangla: true), 'Hi বন্ধু');
      expect(renderMessageText('Hi {name}', name: ' Rina '), 'Hi Rina');
      expect(renderMessageText('{restaurant}{code}'), '');
    });
  });

  group('SMS length', () {
    test('plain English text holds 160 characters', () {
      final a = smsInfo('a' * 160);
      expect([a.characters, a.parts, a.unicode, a.perPart], [160, 1, false, 160]);
      final b = smsInfo('a' * 161);
      expect([b.parts, b.perPart, b.isLong], [2, 153, true]);
      expect(smsInfo('a' * 306).parts, 2);
      expect(smsInfo('a' * 307).parts, 3);
    });

    test('an empty text takes no message', () {
      final e = smsInfo('');
      expect([e.characters, e.parts, e.remaining], [0, 0, 160]);
    });

    test('extended GSM characters count twice', () {
      final i = smsInfo('{}[]');
      expect([i.characters, i.unicode], [8, false]);
      expect(smsInfo('a' * 159 + '[').parts, 2);
      expect(smsInfo('€').characters, 2);
    });

    test('Bangla text holds 70 characters', () {
      final a = smsInfo('আ' * 70);
      expect([a.unicode, a.parts, a.perPart], [true, 1, 70]);
      final b = smsInfo('আ' * 71);
      expect([b.parts, b.perPart], [2, 67]);
      expect(smsInfo('আ' * 134).parts, 2);
      expect(smsInfo('আ' * 135).parts, 3);
    });

    test('one Bangla letter makes the whole text Unicode', () {
      expect(smsInfo('Hello আ').unicode, isTrue);
      expect(smsInfo('Hello').unicode, isFalse);
    });

    test('remaining counts what is left in the part', () {
      expect(smsInfo('a' * 100).remaining, 60);
      expect(smsInfo('a' * 200).remaining, 306 - 200);
    });

    test('the estimate adds the restaurant, the link and the line about stopping offers', () {
      final short = smsEstimate('Hi {name}', restaurant: 'Cafe');
      // "Cafe: Hi Customer To stop offers, change it in your account."
      expect(short.characters, 'Cafe: Hi Customer ${optOutLineEn}'.length);
      expect(short.parts, 1);
      final named = smsEstimate('Hi {name} from {restaurant}', restaurant: 'Cafe');
      expect(named.characters, 'Hi Customer from Cafe $optOutLineEn'.length, reason: 'no prefix when the text names the restaurant');
      final link = smsEstimate('Order {link}', restaurant: 'Cafe');
      expect(link.characters, 'Cafe: Order $sampleMenuLink $optOutLineEn'.length);
    });

    test('a Bangla estimate is Unicode and a long text takes more messages', () {
      final bn = smsEstimate('ধন্যবাদ {name}', restaurant: 'ক্যাফে', bangla: true);
      expect(bn.unicode, isTrue);
      final long = smsEstimate('a' * 200, restaurant: 'Cafe');
      expect(long.isLong, isTrue);
    });

    test('smsInfoText', () {
      expect(smsInfoText(smsInfo('a' * 100)), '100 characters, 1 message');
      expect(smsInfoText(smsInfo('a' * 200)), '200 characters, 2 messages');
      expect(smsInfoText(smsInfo('আ' * 10)), '10 characters, 1 message. Bangla text holds fewer characters.');
    });
  });

  group('automations', () {
    test('four kinds with starting texts that pass the placeholder check', () {
      expect(automationKinds.map((k) => k.key), ['welcome', 'thank_you', 'win_back', 'birthday']);
      for (final k in automationKinds) {
        expect(unknownPlaceholders(k.bodyEn), isEmpty, reason: k.key);
        expect(unknownPlaceholders(k.bodyBn), isEmpty, reason: k.key);
        expect(k.bodyEn, contains('{name}'));
        expect(k.whenLabel, isNotEmpty);
      }
      expect(automationKind('win_back')!.unit, TriggerUnit.days);
      expect(automationKind('welcome')!.unit, TriggerUnit.hours);
      expect(automationKind('nothing'), isNull);
      expect(automationKind(null), isNull);
    });

    test('triggerText', () {
      expect(triggerText('welcome', 24), '24 hours after the first order');
      expect(triggerText('welcome', 1), '1 hour after the first order');
      expect(triggerText('welcome', 0), 'Right after the first order');
      expect(triggerText('thank_you', 2), '2 hours after each order');
      expect(triggerText('win_back', 45), '45 days after the last order');
      expect(triggerText('birthday', 0), 'On the birthday');
      expect(triggerText('birthday', 3), '3 days before the birthday');
      expect(triggerText('birthday', 1), '1 day before the birthday');
      expect(triggerText('win_back', null), '45 days after the last order');
      expect(triggerText(null, null), 'When due');
    });
  });

  group('status and actions', () {
    test('labels and tones', () {
      expect(campaignStatusLabel('draft'), 'Draft');
      expect(campaignStatusLabel('scheduled'), 'Scheduled');
      expect(campaignStatusLabel('active'), 'Running');
      expect(campaignStatusLabel('paused'), 'Paused');
      expect(campaignStatusLabel('completed'), 'Sent');
      expect(campaignStatusLabel('cancelled'), 'Cancelled');
      expect(campaignStatusTone('active'), 'success');
      expect(campaignStatusTone('paused'), 'warning');
      expect(campaignStatusTone('cancelled'), 'danger');
      expect(campaignStatusTone('scheduled'), 'info');
      expect(campaignStatusTone('draft'), 'neutral');
      expect(messageStatusLabel('queued'), 'Waiting');
      expect(messageStatusLabel('sent'), 'Sent');
      expect(messageStatusLabel('failed'), 'Failed');
      expect(messageStatusTone('failed'), 'danger');
      expect(messageStatusTone('sent'), 'success');
      expect(messageStatusTone('queued'), 'neutral');
    });

    test('a draft can be edited, launched, cancelled and deleted', () {
      final a = campaignActions(camp());
      expect([a.edit, a.launch, a.cancel, a.delete], [true, true, true, true]);
      expect([a.sendNow, a.pause, a.resume, a.backToDraft], [false, false, false, false]);
    });

    test('a scheduled one-time campaign can be sent now or taken back', () {
      final a = campaignActions(camp(status: 'scheduled'));
      expect([a.edit, a.sendNow, a.backToDraft, a.cancel], [true, true, true, true]);
      expect([a.launch, a.delete], [false, false]);
    });

    test('a running automation can only be paused or cancelled', () {
      final a = campaignActions(camp(kind: 'automation', status: 'active', automation: 'welcome', trigger: 24));
      expect([a.pause, a.cancel], [true, true]);
      expect([a.edit, a.delete, a.launch], [false, false, false]);
    });

    test('a paused automation can be edited, resumed or cancelled', () {
      final a = campaignActions(camp(kind: 'automation', status: 'paused'));
      expect([a.edit, a.resume, a.cancel], [true, true, true]);
      expect(a.pause, isFalse);
    });

    test('a sent campaign has no actions and a cancelled one can be deleted', () {
      final done = campaignActions(camp(status: 'completed'));
      expect([done.edit, done.launch, done.cancel, done.delete, done.sendNow], [false, false, false, false, false]);
      final gone = campaignActions(camp(status: 'cancelled'));
      expect([gone.delete, gone.edit, gone.launch], [true, false, false]);
    });

    test('words and lines', () {
      expect(launchLabel(camp()), 'Schedule campaign');
      expect(launchLabel(camp(kind: 'automation')), 'Start automation');
      expect(campaignKindLabel(camp()), 'One time');
      expect(campaignKindLabel(camp(kind: 'automation', automation: 'birthday')), 'Birthday');
      expect(campaignKindLabel(camp(kind: 'automation')), 'Automation');
      expect(channelLabel('email'), 'Email');
      expect(channelLabel('sms'), 'SMS');
      expect(quietText(21, 9), '21:00 to 09:00');
      expect(quietText(0, 0), 'No quiet hours');
      expect(campaignSubtitle(camp(kind: 'automation', automation: 'welcome', trigger: 24)), 'Welcome. SMS. 24 hours after the first order');
      expect(campaignSubtitle(camp()), 'One time. SMS');
      final scheduled = Campaign(id: 'c', name: 'n', kind: 'one_time', status: 'scheduled', sendAt: DateTime.utc(2026, 12, 20));
      expect(campaignSubtitle(scheduled, when: (d) => 'on ${d.day}'), 'One time. SMS. Sends on 20');
      expect(percentText(1, 4), '25%');
      expect(percentText(2, 3), '67%');
      expect(percentText(5, 0), '0%');
    });
  });

  group('CampaignDraft', () {
    test('a good draft has no problems', () {
      expect(okDraft().validate(), isEmpty);
    });

    test('a name is needed and limited', () {
      expect(okDraft().copyWith(name: ' ').validate().keys, ['name']);
      expect(okDraft().copyWith(name: 'a' * 81).validate().keys, ['name']);
    });

    test('a one-time campaign needs an audience', () {
      final d = okDraft().copyWith(presetKey: null);
      expect(d.validate().keys, ['audience']);
      expect(d.copyWith(segmentId: 's1').validate(), isEmpty);
    });

    test('a message is needed, in either language', () {
      expect(okDraft().copyWith(bodyEn: ' ').validate()['body'], contains('Write the message'));
      expect(okDraft().copyWith(bodyEn: '', bodyBn: 'হ্যালো').validate(), isEmpty);
      expect(okDraft().copyWith(bodyEn: 'a' * 601).validate()['body'], contains('600'));
    });

    test('a misspelled placeholder is named', () {
      expect(okDraft().copyWith(bodyEn: 'Hi {nmae}').validate()['body'], '{nmae} is not a known placeholder. Use {name}, {restaurant}, {code} or {link}.');
    });

    test('{code} needs an offer', () {
      final d = okDraft().copyWith(bodyEn: 'Use {code} now');
      expect(d.validate().keys, ['promo']);
      expect(d.copyWith(promoId: 'p1').validate(), isEmpty);
      expect(okDraft().copyWith(bodyEn: 'Hi', subjectEn: 'Use {code}').validate().keys, ['promo']);
    });

    test('an email needs a subject', () {
      final d = okDraft().copyWith(channel: 'email');
      expect(d.validate().keys, ['subject']);
      expect(d.copyWith(subjectBn: 'বিষয়').validate(), isEmpty);
      expect(d.copyWith(subjectEn: 'a' * 121).validate()['subject'], contains('120'));
    });

    test('limits', () {
      expect(okDraft().copyWith(cooldownDays: 400).validate().keys, ['cooldown']);
      expect(okDraft().copyWith(cooldownDays: -1).validate().keys, ['cooldown']);
      expect(okDraft().copyWith(perRunLimit: 0).validate().keys, ['limit']);
      expect(okDraft().copyWith(perRunLimit: 5001).validate().keys, ['limit']);
      expect(okDraft().copyWith(quietFrom: 24).validate().keys, ['quiet']);
      expect(okDraft().copyWith(quietTo: -1).validate().keys, ['quiet']);
      expect(okDraft().copyWith(cooldownDays: 0, perRunLimit: 1, quietFrom: 0, quietTo: 0).validate(), isEmpty);
    });

    test('automations need a type and a time, and need no audience', () {
      final d = CampaignDraft.automationOf('welcome');
      expect(d.validate(), isEmpty);
      expect(d.isAutomation, isTrue);
      expect([d.name, d.triggerValue, d.bodyEn.isNotEmpty, d.bodyBn.isNotEmpty], ['Welcome', 24, true, true]);
      expect(d.copyWith(automation: null).validate().keys, ['automation']);
      expect(d.copyWith(triggerValue: null).validate().keys, ['trigger']);
      expect(d.copyWith(triggerValue: 366).validate().keys, ['trigger']);
      expect(CampaignDraft.automationOf('win_back').copyWith(triggerValue: 0).validate()['trigger'], contains('at least 1 day'));
      expect(CampaignDraft.automationOf('birthday').validate(), isEmpty);
      expect(CampaignDraft.automationOf('birthday').triggerValue, 0);
      expect(CampaignDraft.automationOf('nothing').validate().keys, contains('automation'));
    });

    test('every automation starting text passes validation', () {
      for (final k in automationKinds) {
        expect(CampaignDraft.automationOf(k.key).validate(), isEmpty, reason: k.key);
      }
    });

    test('from copies a campaign and copyWith keeps or clears fields', () {
      final c = Campaign(
        id: 'c1',
        name: 'Welcome',
        kind: 'automation',
        automation: 'welcome',
        triggerValue: 24,
        segmentId: 's1',
        channel: 'email',
        subjectEn: 'S',
        bodyEn: 'B',
        promoId: 'p1',
        cooldownDays: 3,
        perRunLimit: 10,
        quietFrom: 20,
        quietTo: 7,
      );
      final d = CampaignDraft.from(c);
      expect([d.id, d.name, d.kind, d.automation, d.triggerValue, d.segmentId, d.channel, d.subjectEn, d.bodyEn, d.promoId], ['c1', 'Welcome', 'automation', 'welcome', 24, 's1', 'email', 'S', 'B', 'p1']);
      expect([d.cooldownDays, d.perRunLimit, d.quietFrom, d.quietTo], [3, 10, 20, 7]);
      expect(d.copyWith(name: 'x').segmentId, 's1');
      expect(d.copyWith(segmentId: null).segmentId, isNull);
      expect(d.copyWith(promoId: null).promoId, isNull);
      expect(d.copyWith().id, 'c1');
    });

    test('rpcParams match save_campaign for a one-time campaign', () {
      final sendAt = DateTime.utc(2026, 12, 20, 4, 30);
      final d = CampaignDraft(
        id: 'c1',
        name: ' Offer ',
        presetKey: 'returning',
        bodyEn: ' Hi ',
        subjectEn: ' ',
        promoId: 'p1',
        sendAt: sendAt,
        cooldownDays: 7,
      );
      expect(d.rpcParams('biz'), {
        'p_business_id': 'biz',
        'p_name': 'Offer',
        'p_kind': 'one_time',
        'p_channel': 'sms',
        'p_automation': null,
        'p_trigger_value': null,
        'p_segment_id': null,
        'p_preset_key': 'returning',
        'p_subject_en': null,
        'p_subject_bn': null,
        'p_body_en': 'Hi',
        'p_body_bn': null,
        'p_promo_id': 'p1',
        'p_send_at': '2026-12-20T04:30:00.000Z',
        'p_cooldown_days': 7,
        'p_per_run_limit': 500,
        'p_quiet_from': 21,
        'p_quiet_to': 9,
        'p_campaign_id': 'c1',
      });
    });

    test('a saved segment wins over a group, and an automation sends its time', () {
      final d = CampaignDraft.automationOf('thank_you').copyWith(segmentId: 's1', presetKey: 'loyal');
      final p = d.rpcParams('biz');
      expect(p['p_segment_id'], 's1');
      expect(p['p_preset_key'], isNull);
      expect(p['p_automation'], 'thank_you');
      expect(p['p_trigger_value'], 2);
      expect(p['p_send_at'], isNull);
    });
  });

  group('dates and notes', () {
    test('formatDateTime', () {
      expect(formatDateTime(null), '');
      expect(formatDateTime(DateTime(2026, 12, 11, 9, 5)), '11 Dec 2026, 09:05');
      expect(formatDateTime(DateTime(2026, 12, 11, 21, 30)), '11 Dec 2026, 21:30');
    });

    test('hours', () {
      expect(hoursOfDay.length, 24);
      expect(hourLabel(0), '00:00');
      expect(hourLabel(21), '21:00');
    });

    test('audienceNotes names each group that is left out', () {
      const none = CampaignPreview(
        audienceKnown: true, members: 5, consented: 5, notConsented: 0, noEmail: 0, inCooldown: 0, dueNow: 5, eligibleNow: 5,
        exampleEn: ExampleMessage(), exampleBn: ExampleMessage(),
      );
      expect(audienceNotes(none, email: true), isEmpty);
      const some = CampaignPreview(
        audienceKnown: true, members: 9, consented: 6, notConsented: 3, noEmail: 1, inCooldown: 1, dueNow: 9, eligibleNow: 4,
        exampleEn: ExampleMessage(), exampleBn: ExampleMessage(),
      );
      expect(audienceNotes(some, email: false), [
        '3 customers have not agreed to offers and will not be messaged.',
        '1 customer was messaged recently and is waiting out the cooldown.',
      ]);
      expect(audienceNotes(some, email: true)[1], '1 customer has no email address.');
    });
  });
}
