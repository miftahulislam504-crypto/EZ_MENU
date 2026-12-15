import '../../core/utils/json_utils.dart';

/// One person of the team, for pickers (names and roles only; the database
/// shows this list to every member of the business).
class TeamMember {
  const TeamMember({
    required this.userId,
    required this.name,
    this.role,
    this.roleName,
    this.isActive = true,
    this.branchIds = const <String>[],
  });

  final String userId;
  final String name;

  /// owner, admin, manager, cashier, waiter or kitchen.
  final String? role;

  /// The custom role name, when the person has one.
  final String? roleName;
  final bool isActive;

  /// Branches the person is limited to. Empty means every branch.
  final List<String> branchIds;

  bool get isOwner => role == 'owner';

  /// Works at [branchId]: owners and people without a branch limit work at
  /// all of them. This is the rule the database uses to accept an assignment.
  bool worksAt(String branchId) => isOwner || branchIds.isEmpty || branchIds.contains(branchId);

  factory TeamMember.fromJson(Map<String, dynamic> j) => TeamMember(
        userId: j.requireStr('user_id'),
        name: j.str('full_name') ?? 'Staff member',
        role: j.str('role'),
        roleName: j.str('role_name'),
        isActive: j.boolean('is_active', fallback: true),
        branchIds: j.stringList('branch_ids'),
      );
}

/// Active people who can be put in charge of a table or an order at
/// [branchId], waiters first.
List<TeamMember> assignableAt(Iterable<TeamMember> team, String branchId) {
  final list = [
    for (final m in team)
      if (m.isActive && m.worksAt(branchId)) m,
  ];
  int rank(TeamMember m) => m.role == 'waiter' ? 0 : 1;
  list.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return list;
}

/// The name of [userId] in [team], or null.
String? teamName(Iterable<TeamMember> team, String? userId) {
  if (userId == null) return null;
  for (final m in team) {
    if (m.userId == userId) return m.name;
  }
  return null;
}
