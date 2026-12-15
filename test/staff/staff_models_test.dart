import 'package:ez_menu/core/logic/access.dart';
import 'package:ez_menu/features/staff/staff_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('StaffDirectory.tryParse', () {
    final data = {
      'members': [
        {
          'user_id': 'u1',
          'full_name': 'Nadia Rahman',
          'email': 'nadia@example.com',
          'role': 'manager',
          'is_active': true,
          'is_owner': false,
          'pin_set': true,
          'branch_ids': ['b1', 'b2'],
          'joined_at': '2026-11-20T06:00:00Z',
        },
        {'user_id': 'u2', 'email': 'rafiq@example.com', 'role': 'waiter', 'is_active': false},
        {'user_id': 'u3', 'role': 'owner', 'is_owner': true},
      ],
      'invites': [
        {
          'id': 'i1',
          'email': 'new@example.com',
          'role': 'cashier',
          'custom_role_id': 'r1',
          'role_name': 'Shift lead',
          'expires_at': '2026-12-20T00:00:00Z',
          'expired': false,
        },
      ],
      'roles': [
        {
          'id': 'r1',
          'name': 'Shift lead',
          'base_role': 'cashier',
          'permissions': ['reports.view', 'orders.operate', 'bogus', 'orders.operate'],
          'members': 2,
        },
      ],
      'caller_permissions': ['orders.operate', 'staff.manage', 'bogus'],
    };

    test('reads members, invitations and roles', () {
      final dir = StaffDirectory.tryParse(data)!;
      expect(dir.members, hasLength(3));
      expect(dir.members.first.name, 'Nadia Rahman');
      expect(dir.members.first.pinSet, isTrue);
      expect(dir.members.first.branchIds, ['b1', 'b2']);
      expect(dir.members.first.joinedAt, isNotNull);
      expect(dir.invites.single.roleName, 'Shift lead');
      expect(dir.invites.single.customRoleId, 'r1');
      expect(dir.roles.single.members, 2);
    });

    test('names fall back to the email, then to a plain word', () {
      final dir = StaffDirectory.tryParse(data)!;
      expect(dir.members[1].name, 'rafiq@example.com');
      expect(dir.members[1].isActive, isFalse);
      expect(dir.members[2].name, 'Staff member');
      expect(dir.members[2].isOwner, isTrue);
    });

    test('permissions are cleaned to known keys in catalog order', () {
      final dir = StaffDirectory.tryParse(data)!;
      expect(dir.roles.single.permissions, [Perm.ordersOperate, Perm.reportsView]);
      expect(dir.callerPermissions, {Perm.ordersOperate, Perm.staffManage});
    });

    test('lookups by id', () {
      final dir = StaffDirectory.tryParse(data)!;
      expect(dir.member('u2')!.role, 'waiter');
      expect(dir.member('nobody'), isNull);
      expect(dir.role('r1')!.name, 'Shift lead');
      expect(dir.role('nope'), isNull);
    });

    test('a refusal or a wrong shape gives nothing', () {
      expect(StaffDirectory.tryParse({'error': 'forbidden'}), isNull);
      expect(StaffDirectory.tryParse(null), isNull);
      expect(StaffDirectory.tryParse(<String, dynamic>{})!.members, isEmpty);
    });
  });

  group('ActivityRow', () {
    test('reads a list of rows', () {
      final rows = ActivityRow.tryParseList({
        'rows': [
          {
            'at': '2026-12-02T10:00:00Z',
            'actor_name': 'Nadia',
            'source': 'order',
            'action': 'status:ready',
            'order_no': 'A-7',
            'order_id': 'o1',
          },
          {'action': 'staff.joined'},
        ],
      })!;
      expect(rows, hasLength(2));
      expect(rows.first.source, 'order');
      expect(rows.first.orderNo, 'A-7');
      expect(rows.last.source, 'staff');
      expect(ActivityRow.tryParseList({'error': 'x'}), isNull);
      expect(ActivityRow.tryParseList(1), isNull);
    });
  });

  group('PinResult', () {
    test('reads each answer of verify_my_pin', () {
      expect(PinResult.fromJson({'ok': true}).ok, isTrue);
      final wrong = PinResult.fromJson({'ok': false, 'error': 'wrong', 'attempts_left': 2});
      expect(wrong.isWrong, isTrue);
      expect(wrong.attemptsLeft, 2);
      final locked = PinResult.fromJson({'ok': false, 'error': 'locked', 'locked_until': '2026-12-02T10:10:00Z'});
      expect(locked.isLocked, isTrue);
      expect(locked.lockedUntil, isNotNull);
      expect(PinResult.fromJson({'ok': false, 'error': 'no_pin'}).noPin, isTrue);
      expect(PinResult.fromJson({'ok': false, 'error': 'signed_out'}).signedOut, isTrue);
    });

    test('an unreadable answer counts as a wrong PIN, never as a pass', () {
      final r = PinResult.fromJson('garbage');
      expect(r.ok, isFalse);
      expect(r.isWrong, isTrue);
    });
  });
}
