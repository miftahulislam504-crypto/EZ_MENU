import 'package:ez_menu/core/logic/access.dart';
import 'package:ez_menu/features/staff/staff_logic.dart';
import 'package:ez_menu/features/staff/staff_models.dart';
import 'package:flutter_test/flutter_test.dart';

StaffMember member(
  String id, {
  String? role = 'waiter',
  bool owner = false,
  bool active = true,
  String? roleName,
  List<String> branches = const <String>[],
}) =>
    StaffMember(
      userId: id,
      name: 'Person $id',
      role: role,
      isOwner: owner,
      isActive: active,
      roleName: roleName,
      branchIds: branches,
    );

ActivityRow row(String action, {String? summary, String source = 'staff', String? orderId, DateTime? at}) =>
    ActivityRow(at: at ?? DateTime(2026, 12, 2, 10), action: action, summary: summary, source: source, orderId: orderId);

void main() {
  final everything = Perm.all.toSet();
  final managerPerms = roleDefaultPermissions('manager');

  group('roles', () {
    test('the owner is never handed out', () {
      expect(assignableBuiltInRoles.contains('owner'), isFalse);
      expect(assignableBuiltInRoles.first, 'admin');
    });

    test('every built-in role has a blurb', () {
      for (final role in ['owner', ...assignableBuiltInRoles]) {
        expect(roleBlurb(role), isNotEmpty, reason: role);
      }
      expect(roleBlurb('guest'), '');
    });

    test('a custom role brings its own permissions, a built-in one its defaults', () {
      const custom = StaffRole(
        id: 'r1',
        name: 'Floor lead',
        baseRole: 'waiter',
        permissions: [Perm.ordersOperate, Perm.ordersPayment],
      );
      expect(permissionsOf('waiter', custom), {Perm.ordersOperate, Perm.ordersPayment});
      expect(permissionsOf('waiter', null), roleDefaultPermissions('waiter'));
      expect(permissionsOf(null, null), isEmpty);
    });

    test('covers and missing permissions', () {
      expect(covers(everything, managerPerms), isTrue);
      expect(covers(managerPerms, everything), isFalse);
      expect(covers(<String>{}, <String>{}), isTrue);
      expect(
        missingPermissions({Perm.ordersOperate}, [Perm.ordersPayment, Perm.ordersOperate, 'not.a.key']),
        [Perm.ordersPayment],
      );
    });
  });

  group('role choices', () {
    const custom = StaffRole(
      id: 'r1',
      name: 'Shift lead',
      baseRole: 'cashier',
      permissions: [Perm.ordersOperate, Perm.ordersCreate, Perm.staffManage],
    );

    test('built-in roles come first, then custom ones', () {
      final choices = roleChoices(StaffDirectory(roles: const [custom], callerPermissions: everything));
      expect([for (final c in choices) c.key], ['admin', 'manager', 'cashier', 'waiter', 'kitchen', 'cashier:r1']);
      expect(choices.every((c) => c.allowed), isTrue);
      expect(choices.last.label, 'Shift lead');
      expect(choices.first.label, 'Admin');
    });

    test('a manager cannot hand out admin or a role that can manage staff', () {
      final choices = roleChoices(StaffDirectory(roles: const [custom], callerPermissions: managerPerms));
      final allowed = {for (final c in choices) c.key: c.allowed};
      expect(allowed['admin'], isFalse);
      expect(allowed['manager'], isTrue);
      expect(allowed['cashier'], isTrue);
      expect(allowed['waiter'], isTrue);
      expect(allowed['cashier:r1'], isFalse);
    });

    test('the choice of a member is found by role or by custom role', () {
      final choices = roleChoices(StaffDirectory(roles: const [custom], callerPermissions: everything));
      expect(choiceFor(choices, role: 'waiter', customRoleId: null)!.key, 'waiter');
      expect(choiceFor(choices, role: 'cashier', customRoleId: 'r1')!.key, 'cashier:r1');
      expect(choiceFor(choices, role: 'cashier', customRoleId: null)!.key, 'cashier');
      expect(choiceFor(choices, role: 'owner', customRoleId: null), isNull);
      expect(choiceFor(choices, role: 'waiter', customRoleId: 'gone'), isNull);
    });

    test('the blurb of a custom role falls back to its base role', () {
      final choices = roleChoices(StaffDirectory(roles: const [custom], callerPermissions: everything));
      expect(choices.last.blurb, 'Based on Cashier.');
      const described = StaffRole(id: 'r2', name: 'X', baseRole: 'waiter', description: 'Looks after the patio.');
      final more = roleChoices(StaffDirectory(roles: const [described], callerPermissions: everything));
      expect(more.last.blurb, 'Looks after the patio.');
    });
  });

  group('who may be changed', () {
    test('not the owner, not yourself, not someone above you', () {
      expect(
        whyCannotEdit(member: member('o', owner: true, role: 'owner'), callerPermissions: everything, callerId: 'me'),
        'The owner cannot be changed.',
      );
      expect(
        whyCannotEdit(member: member('me'), callerPermissions: everything, callerId: 'me'),
        'You cannot change your own role or access.',
      );
      expect(
        whyCannotEdit(member: member('a', role: 'admin'), callerPermissions: managerPerms, callerId: 'me'),
        'This person can do more than you can, so only someone above you may change them.',
      );
    });

    test('a person at or below you can be changed', () {
      expect(whyCannotEdit(member: member('w'), callerPermissions: managerPerms, callerId: 'me'), isNull);
      expect(whyCannotEdit(member: member('m', role: 'manager'), callerPermissions: managerPerms, callerId: 'me'), isNull);
    });

    test('a custom role is judged by its own permissions', () {
      const strong = StaffRole(id: 'r', name: 'Strong', baseRole: 'waiter', permissions: [Perm.staffManage]);
      expect(
        whyCannotEdit(
          member: member('x'),
          callerPermissions: managerPerms,
          callerId: 'me',
          memberCustomRole: strong,
        ),
        isNotNull,
      );
    });
  });

  group('forms', () {
    test('invitation', () {
      expect(inviteProblem(email: 'nadia@example.com', roleKey: 'waiter'), isNull);
      expect(inviteProblem(email: ' nadia@example.com ', roleKey: 'waiter'), isNull);
      expect(inviteProblem(email: 'nadia', roleKey: 'waiter'), 'Enter a valid email address.');
      expect(inviteProblem(email: 'a@b', roleKey: 'waiter'), 'Enter a valid email address.');
      expect(inviteProblem(email: 'nadia@example.com', roleKey: null), 'Choose a role.');
    });

    test('role name', () {
      expect(roleNameProblem('A'), 'Give the role a name of at least 2 characters.');
      expect(roleNameProblem('  '), 'Give the role a name of at least 2 characters.');
      expect(roleNameProblem('Floor lead'), isNull);
      expect(roleNameProblem('x' * 41), 'Keep the name to 40 characters or fewer.');
      expect(roleNameProblem('x' * 40), isNull);
    });
  });

  group('the permission matrix', () {
    test('switching a permission on and off', () {
      final on = togglePermission({Perm.ordersOperate}, Perm.ordersPayment, true, baseRole: 'cashier');
      expect(on, {Perm.ordersOperate, Perm.ordersPayment});
      final off = togglePermission(on, Perm.ordersPayment, false, baseRole: 'cashier');
      expect(off, {Perm.ordersOperate});
    });

    test('anyone but kitchen staff always keeps work orders', () {
      final next = togglePermission({Perm.ordersOperate}, Perm.ordersOperate, false, baseRole: 'waiter');
      expect(next.contains(Perm.ordersOperate), isTrue);
      final kitchen = togglePermission({Perm.ordersOperate}, Perm.ordersOperate, false, baseRole: 'kitchen');
      expect(kitchen.contains(Perm.ordersOperate), isFalse);
    });

    test('changing the base role starts from its defaults, limited to what the caller has', () {
      expect(permissionsForBase('waiter', everything), roleDefaultPermissions('waiter'));
      expect(permissionsForBase('manager', {Perm.ordersOperate, Perm.reportsView}), {Perm.ordersOperate, Perm.reportsView});
    });
  });

  group('team list text', () {
    final names = {'b1': 'Gulshan', 'b2': 'Banani'};

    test('branch scope', () {
      expect(branchScopeText(const [], names), 'Every branch');
      expect(branchScopeText(const ['b1', 'b2'], names), 'Gulshan, Banani');
      expect(branchScopeText(const ['b9'], names), 'A branch');
    });

    test('member line', () {
      expect(memberLine(member('1', role: 'waiter'), names), 'Waiter');
      expect(memberLine(member('1', role: 'waiter', branches: ['b1']), names), 'Waiter, Gulshan');
      expect(memberLine(member('1', role: 'cashier', roleName: 'Shift lead'), names), 'Shift lead');
      expect(memberLine(member('1', role: 'waiter', active: false, branches: ['b1']), names), 'Waiter, No access');
    });

    test('invitation expiry', () {
      final now = DateTime(2026, 12, 2, 12);
      StaffInvite invite(DateTime? end, {bool expired = false}) =>
          StaffInvite(id: 'i', email: 'a@b.co', expiresAt: end, expired: expired);
      expect(inviteExpiryText(invite(now.add(const Duration(days: 9, hours: 3))), now), 'Expires in 9 days');
      expect(inviteExpiryText(invite(now.add(const Duration(days: 1, hours: 2))), now), 'Expires in 1 day');
      expect(inviteExpiryText(invite(now.add(const Duration(hours: 5))), now), 'Expires today');
      expect(inviteExpiryText(invite(now.subtract(const Duration(minutes: 1))), now), 'Expired');
      expect(inviteExpiryText(invite(now.add(const Duration(days: 3)), expired: true), now), 'Expired');
      expect(inviteExpiryText(invite(null), now), 'Expired');
    });
  });

  group('activity log', () {
    test('the summary of the database wins', () {
      expect(activityTitle(row('staff.invited', summary: 'Invited Nadia as Waiter')), 'Invited Nadia as Waiter');
    });

    test('known codes have plain sentences', () {
      expect(activityTitle(row('staff.invited')), 'Invited someone to the team');
      expect(activityTitle(row('staff.role_saved')), 'Saved a role');
      expect(activityTitle(row('staff.pin_set')), 'Set a PIN lock');
      expect(activityTitle(row('status:out_for_delivery')), 'Moved the order to out for delivery');
      expect(activityTitle(row('menu.price_changed')), 'menu price changed');
    });

    test('the kind comes from the source, the order or the code', () {
      expect(activityKind(row('status:ready', source: 'order')), ActivityKind.order);
      expect(activityKind(row('anything', orderId: 'o1')), ActivityKind.order);
      expect(activityKind(row('staff.updated')), ActivityKind.team);
      expect(activityKind(row('settings.saved')), ActivityKind.other);
    });

    test('rows are grouped by day and keep the order given', () {
      final groups = groupActivityByDay([
        row('a', at: DateTime(2026, 12, 2, 18)),
        row('b', at: DateTime(2026, 12, 2, 9)),
        row('c', at: DateTime(2026, 12, 1, 23)),
      ]);
      expect(groups.keys.toList(), [DateTime(2026, 12, 2), DateTime(2026, 12, 1)]);
      expect([for (final r in groups[DateTime(2026, 12, 2)]!) r.action], ['a', 'b']);
    });
  });

  group('the PIN', () {
    test('accepts 4 to 6 digits', () {
      expect(pinProblem('2580'), isNull);
      expect(pinProblem('135790'), isNull);
    });

    test('refuses the wrong length or letters', () {
      expect(pinProblem('123'), 'Use 4 to 6 digits.');
      expect(pinProblem('1234567'), 'Use 4 to 6 digits.');
      expect(pinProblem('12a4'), 'Use 4 to 6 digits.');
      expect(pinProblem(''), 'Use 4 to 6 digits.');
    });

    test('refuses repeats and runs', () {
      expect(pinProblem('1111'), 'Choose a PIN that is not one digit repeated.');
      expect(pinProblem('000000'), 'Choose a PIN that is not one digit repeated.');
      expect(pinProblem('1234'), 'Choose a PIN that is not a run of digits such as 1234.');
      expect(pinProblem('4321'), 'Choose a PIN that is not a run of digits such as 1234.');
      expect(pinProblem('456789'), 'Choose a PIN that is not a run of digits such as 1234.');
    });

    test('failure wording', () {
      final now = DateTime(2026, 12, 2, 12);
      expect(pinFailureText(const PinResult(ok: false, error: 'wrong', attemptsLeft: 3), now), 'That PIN is not right. 3 tries left.');
      expect(pinFailureText(const PinResult(ok: false, error: 'wrong', attemptsLeft: 1), now), 'That PIN is not right. 1 try left.');
      expect(pinFailureText(const PinResult(ok: false, error: 'wrong'), now), 'That PIN is not right.');
      expect(
        pinFailureText(PinResult(ok: false, error: 'locked', lockedUntil: now.add(const Duration(minutes: 9, seconds: 30))), now),
        'Too many wrong tries. Try again in 10 minutes.',
      );
      expect(
        pinFailureText(PinResult(ok: false, error: 'locked', lockedUntil: now.add(const Duration(seconds: 20))), now),
        'Too many wrong tries. Try again in a minute.',
      );
      expect(pinFailureText(const PinResult(ok: false, error: 'locked'), now), 'Too many wrong tries. Try again in a few minutes.');
      expect(pinFailureText(const PinResult(ok: false, error: 'no_pin'), now), 'No PIN is set on this account.');
      expect(pinFailureText(const PinResult(ok: false, error: 'signed_out'), now), 'You are signed out. Sign in again.');
      expect(pinFailureText(const PinResult(ok: false, error: 'other'), now), 'The PIN could not be checked.');
    });

    test('auto lock choices and labels', () {
      expect(autoLockChoices.first, 0);
      expect(autoLockLabel(0), 'Never');
      expect(autoLockLabel(1), 'After 1 minute');
      expect(autoLockLabel(15), 'After 15 minutes');
    });

    test('the screen locks after the chosen time away, and only with a PIN', () {
      final now = DateTime(2026, 12, 2, 12);
      bool lock({bool pin = true, int minutes = 5, DateTime? left, DateTime? at}) =>
          shouldAutoLock(pinSet: pin, minutes: minutes, leftAt: left, now: at ?? now);
      expect(lock(left: now.subtract(const Duration(minutes: 6))), isTrue);
      expect(lock(left: now.subtract(const Duration(minutes: 5))), isTrue);
      expect(lock(left: now.subtract(const Duration(minutes: 4))), isFalse);
      expect(lock(left: now.subtract(const Duration(hours: 5)), pin: false), isFalse);
      expect(lock(left: now.subtract(const Duration(hours: 5)), minutes: 0), isFalse);
      expect(lock(left: null), isFalse);
    });
  });
}
