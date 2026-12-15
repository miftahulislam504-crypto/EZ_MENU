import '../../core/logic/access.dart';
import '../orders/order_permissions.dart' show MemberRole;
import 'staff_models.dart';

/// The built-in roles a person can be given (the owner is only ever one person).
const List<String> assignableBuiltInRoles = [
  MemberRole.admin,
  MemberRole.manager,
  MemberRole.cashier,
  MemberRole.waiter,
  MemberRole.kitchen,
];

/// One line on what a built-in role is for.
String roleBlurb(String role) {
  switch (role) {
    case MemberRole.owner:
      return 'Everything, including billing and team.';
    case MemberRole.admin:
      return 'Everything except being the owner.';
    case MemberRole.manager:
      return 'Runs the shift: orders, payments, menu, prices and reports.';
    case MemberRole.cashier:
      return 'Takes orders and payments, runs tables and deliveries.';
    case MemberRole.waiter:
      return 'Takes orders and looks after tables.';
    case MemberRole.kitchen:
      return 'Works the kitchen display and marks dishes sold out.';
  }
  return '';
}

/// What a person with [role] and the optional custom [customRole] may do.
Set<String> permissionsOf(String? role, StaffRole? customRole) {
  if (customRole != null) return customRole.permissions.toSet();
  return roleDefaultPermissions(role);
}

/// True when everything in [wanted] is also in [have]: the rule behind "you
/// cannot give more than you have".
bool covers(Set<String> have, Set<String> wanted) => wanted.every(have.contains);

/// Permissions that [have] lacks, in catalog order.
List<String> missingPermissions(Set<String> have, Iterable<String> wanted) =>
    [for (final key in Perm.clean(wanted)) if (!have.contains(key)) key];

/// A choice in the role picker: a built-in role or a custom one.
class RoleChoice {
  const RoleChoice({required this.role, this.custom, required this.allowed});

  final String role;
  final StaffRole? custom;

  /// The person choosing may give it.
  final bool allowed;

  /// A key that tells the choices apart: the role, or `role:id` for custom ones.
  String get key => custom == null ? role : '$role:${custom!.id}';

  String get label => custom?.name ?? MemberRole.label(role);

  String get blurb => custom == null ? roleBlurb(role) : (custom!.description ?? 'Based on ${MemberRole.label(role)}.');

  Set<String> get permissions => permissionsOf(role, custom);
}

/// Every role that can be handed out, built-in ones first, with whether the
/// person handing it out may give it.
List<RoleChoice> roleChoices(StaffDirectory directory) {
  final have = directory.callerPermissions;
  return [
    for (final role in assignableBuiltInRoles)
      RoleChoice(role: role, allowed: covers(have, roleDefaultPermissions(role))),
    for (final custom in directory.roles)
      RoleChoice(role: custom.baseRole, custom: custom, allowed: covers(have, custom.permissions.toSet())),
  ];
}

/// The choice that matches a member's role.
RoleChoice? choiceFor(List<RoleChoice> choices, {required String? role, required String? customRoleId}) {
  for (final c in choices) {
    if (customRoleId != null ? c.custom?.id == customRoleId : (c.custom == null && c.role == role)) return c;
  }
  return null;
}

/// Whether the person looking may change [member]: not the owner, not
/// themselves, and not someone who can do more than they can.
String? whyCannotEdit({
  required StaffMember member,
  required Set<String> callerPermissions,
  required String? callerId,
  StaffRole? memberCustomRole,
}) {
  if (member.isOwner) return 'The owner cannot be changed.';
  if (callerId != null && member.userId == callerId) return 'You cannot change your own role or access.';
  final theirs = permissionsOf(member.role, memberCustomRole);
  if (!covers(callerPermissions, theirs)) return 'This person can do more than you can, so only someone above you may change them.';
  return null;
}

/// What is wrong with an invitation form, or null when it can be sent.
String? inviteProblem({required String email, required String? roleKey}) {
  final mail = email.trim();
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(mail)) return 'Enter a valid email address.';
  if (roleKey == null) return 'Choose a role.';
  return null;
}

/// What is wrong with the name of a role, or null when it is fine.
String? roleNameProblem(String name) {
  final text = name.trim();
  if (text.length < 2) return 'Give the role a name of at least 2 characters.';
  if (text.length > 40) return 'Keep the name to 40 characters or fewer.';
  return null;
}

/// Turns one permission on or off, the way the database keeps it. A role that
/// is not the kitchen role always keeps "Work orders", because anyone on a shift
/// needs to see and move orders.
Set<String> togglePermission(Set<String> current, String key, bool on, {required String baseRole}) {
  final next = {...current};
  on ? next.add(key) : next.remove(key);
  if (baseRole != MemberRole.kitchen) next.add(Perm.ordersOperate);
  return next;
}

/// The permissions a role starts with when its base role changes.
Set<String> permissionsForBase(String baseRole, Set<String> caller) =>
    roleDefaultPermissions(baseRole).where(caller.contains).toSet();

/// "Works in every branch" or the names of the branches.
String branchScopeText(List<String> branchIds, Map<String, String> branchNames) {
  if (branchIds.isEmpty) return 'Every branch';
  final names = [for (final id in branchIds) branchNames[id] ?? 'A branch'];
  return names.join(', ');
}

/// A short line for the team list: role and where they work.
String memberLine(StaffMember member, Map<String, String> branchNames) {
  final role = member.roleName ?? MemberRole.label(member.role);
  return [
    role,
    if (!member.isActive) 'No access',
    if (member.isActive && member.branchIds.isNotEmpty) branchScopeText(member.branchIds, branchNames),
  ].join(', ');
}

/// "Expires in 9 days", "Expires today" or "Expired".
String inviteExpiryText(StaffInvite invite, DateTime now) {
  final end = invite.expiresAt;
  if (invite.expired || end == null || !end.isAfter(now)) return 'Expired';
  final days = end.difference(now).inDays;
  if (days <= 0) return 'Expires today';
  return days == 1 ? 'Expires in 1 day' : 'Expires in $days days';
}

// ---- the activity log -----------------------------------------------------------------------

/// A plain sentence for an activity code, used when the database gave no summary.
String activityTitle(ActivityRow row) {
  final summary = (row.summary ?? '').trim();
  if (summary.isNotEmpty) return summary;
  switch (row.action) {
    case 'staff.invited':
      return 'Invited someone to the team';
    case 'staff.invite_revoked':
      return 'Cancelled an invitation';
    case 'staff.joined':
      return 'Joined the team';
    case 'staff.updated':
      return 'Updated a team member';
    case 'staff.signed_out':
      return 'Signed a team member out';
    case 'staff.role_saved':
      return 'Saved a role';
    case 'staff.role_deleted':
      return 'Deleted a role';
    case 'staff.pin_set':
      return 'Set a PIN lock';
    case 'staff.pin_reset':
      return 'Removed a PIN';
  }
  if (row.action.startsWith('status:')) return 'Moved the order to ${row.action.substring(7).replaceAll('_', ' ')}';
  return row.action.replaceAll('_', ' ').replaceAll('.', ' ');
}

/// What kind of event a row is, for its icon and filter.
enum ActivityKind { team, order, other }

ActivityKind activityKind(ActivityRow row) {
  if (row.source == 'order' || row.orderId != null) return ActivityKind.order;
  if (row.action.startsWith('staff.')) return ActivityKind.team;
  return ActivityKind.other;
}

/// Rows grouped by local day, newest day first, keeping the order given.
Map<DateTime, List<ActivityRow>> groupActivityByDay(Iterable<ActivityRow> rows) {
  final out = <DateTime, List<ActivityRow>>{};
  for (final row in rows) {
    final t = row.at.toLocal();
    out.putIfAbsent(DateTime(t.year, t.month, t.day), () => <ActivityRow>[]).add(row);
  }
  return out;
}

// ---- the PIN --------------------------------------------------------------------------------

/// What is wrong with a new PIN, or null when it can be saved. The database
/// applies the same rules: 4 to 6 digits, not a repeat, not a run of digits.
String? pinProblem(String pin) {
  if (!RegExp(r'^[0-9]{4,6}$').hasMatch(pin)) return 'Use 4 to 6 digits.';
  if (RegExp(r'^(.)\1+$').hasMatch(pin)) return 'Choose a PIN that is not one digit repeated.';
  if ('0123456789'.contains(pin) || '9876543210'.contains(pin)) {
    return 'Choose a PIN that is not a run of digits such as 1234.';
  }
  return null;
}

/// The wording after a wrong PIN or a lockout.
String pinFailureText(PinResult result, DateTime now) {
  if (result.isLocked) {
    final until = result.lockedUntil;
    if (until == null) return 'Too many wrong tries. Try again in a few minutes.';
    final minutes = (until.difference(now).inSeconds / 60).ceil();
    if (minutes <= 1) return 'Too many wrong tries. Try again in a minute.';
    return 'Too many wrong tries. Try again in $minutes minutes.';
  }
  if (result.isWrong) {
    final left = result.attemptsLeft;
    if (left == null) return 'That PIN is not right.';
    return left == 1 ? 'That PIN is not right. 1 try left.' : 'That PIN is not right. $left tries left.';
  }
  if (result.noPin) return 'No PIN is set on this account.';
  if (result.signedOut) return 'You are signed out. Sign in again.';
  return 'The PIN could not be checked.';
}

/// Minutes of no touch after which the screen locks. 0 means never.
const List<int> autoLockChoices = [0, 1, 2, 5, 10, 15, 30];

String autoLockLabel(int minutes) {
  if (minutes <= 0) return 'Never';
  return minutes == 1 ? 'After 1 minute' : 'After $minutes minutes';
}

/// True when the screen should lock now: a PIN is set, the person was away from
/// the app (or idle) for at least the chosen time.
bool shouldAutoLock({
  required bool pinSet,
  required int minutes,
  required DateTime? leftAt,
  required DateTime now,
}) {
  if (!pinSet || minutes <= 0 || leftAt == null) return false;
  return now.difference(leftAt) >= Duration(minutes: minutes);
}
