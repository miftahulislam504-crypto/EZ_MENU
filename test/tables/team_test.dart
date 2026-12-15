import 'package:ez_menu/features/staff/team_models.dart';
import 'package:flutter_test/flutter_test.dart';

TeamMember member(String id, String name, String role, {bool active = true, List<String> branches = const []}) =>
    TeamMember(userId: id, name: name, role: role, isActive: active, branchIds: branches);

void main() {
  final team = [
    member('1', 'Zara', 'waiter'),
    member('2', 'Amin', 'cashier'),
    member('3', 'Bela', 'waiter', branches: ['b2']),
    member('4', 'Chitra', 'waiter', branches: ['b1', 'b2']),
    member('5', 'Dev', 'waiter', active: false),
    member('6', 'Owner', 'owner', branches: ['b9']),
  ];

  test('a person works at a branch when unrestricted, listed, or the owner', () {
    expect(team[0].worksAt('b1'), isTrue);
    expect(team[2].worksAt('b1'), isFalse);
    expect(team[2].worksAt('b2'), isTrue);
    expect(team[5].worksAt('b1'), isTrue);
  });

  test('assignable people are active and on the branch, waiters first', () {
    final list = assignableAt(team, 'b1');
    expect(list.map((m) => m.name).toList(), equals(['Chitra', 'Zara', 'Amin', 'Owner']));
    expect(assignableAt(team, 'b2').map((m) => m.name).toList(), equals(['Bela', 'Chitra', 'Zara', 'Amin', 'Owner']));
  });

  test('names are found by id', () {
    expect(teamName(team, '2'), equals('Amin'));
    expect(teamName(team, 'x'), isNull);
    expect(teamName(team, null), isNull);
  });

  test('a member reads from the list reply', () {
    final m = TeamMember.fromJson({
      'user_id': 'u',
      'full_name': 'Wasim',
      'role': 'waiter',
      'role_name': 'Floor lead',
      'is_active': true,
      'branch_ids': ['b1'],
    });
    expect([m.name, m.roleName, m.branchIds], equals(['Wasim', 'Floor lead', ['b1']]));
    expect(TeamMember.fromJson({'user_id': 'u'}).name, equals('Staff member'));
  });
}
