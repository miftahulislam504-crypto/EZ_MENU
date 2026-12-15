import '../../core/logic/access.dart';
import '../../core/utils/json_utils.dart';

/// One person on the team, as the staff manager sees them (`list_staff`).
class StaffMember {
  const StaffMember({
    required this.userId,
    required this.name,
    this.phone,
    this.email,
    this.role,
    this.customRoleId,
    this.roleName,
    this.isActive = true,
    this.isOwner = false,
    this.pinSet = false,
    this.note,
    this.joinedAt,
    this.deactivatedAt,
    this.branchIds = const <String>[],
  });

  final String userId;
  final String name;
  final String? phone;
  final String? email;
  final String? role;
  final String? customRoleId;

  /// The name of the custom role, when the person has one.
  final String? roleName;
  final bool isActive;
  final bool isOwner;
  final bool pinSet;
  final String? note;
  final DateTime? joinedAt;
  final DateTime? deactivatedAt;

  /// Branches the person is limited to. Empty means every branch.
  final List<String> branchIds;

  factory StaffMember.fromJson(Map<String, dynamic> j) => StaffMember(
        userId: j.requireStr('user_id'),
        name: j.str('full_name') ?? j.str('email') ?? 'Staff member',
        phone: j.str('phone'),
        email: j.str('email'),
        role: j.str('role'),
        customRoleId: j.str('custom_role_id'),
        roleName: j.str('role_name'),
        isActive: j.boolean('is_active', fallback: true),
        isOwner: j.boolean('is_owner'),
        pinSet: j.boolean('pin_set'),
        note: j.str('note'),
        joinedAt: j.date('joined_at'),
        deactivatedAt: j.date('deactivated_at'),
        branchIds: j.stringList('branch_ids'),
      );
}

/// An invitation that has not been answered yet.
class StaffInvite {
  const StaffInvite({
    required this.id,
    required this.email,
    this.name,
    this.phone,
    this.role,
    this.customRoleId,
    this.roleName,
    this.branchIds = const <String>[],
    this.expiresAt,
    this.createdAt,
    this.expired = false,
  });

  final String id;
  final String email;
  final String? name;
  final String? phone;
  final String? role;
  final String? customRoleId;
  final String? roleName;
  final List<String> branchIds;
  final DateTime? expiresAt;
  final DateTime? createdAt;
  final bool expired;

  factory StaffInvite.fromJson(Map<String, dynamic> j) => StaffInvite(
        id: j.requireStr('id'),
        email: j.str('email') ?? '',
        name: j.str('full_name'),
        phone: j.str('phone'),
        role: j.str('role'),
        customRoleId: j.str('custom_role_id'),
        roleName: j.str('role_name'),
        branchIds: j.stringList('branch_ids'),
        expiresAt: j.date('expires_at'),
        createdAt: j.date('created_at'),
        expired: j.boolean('expired'),
      );
}

/// A role the business made for itself: a built-in role it starts from and the
/// permissions that role gets.
class StaffRole {
  const StaffRole({
    required this.id,
    required this.name,
    required this.baseRole,
    this.description,
    this.permissions = const <String>[],
    this.members = 0,
  });

  final String id;
  final String name;
  final String baseRole;
  final String? description;
  final List<String> permissions;

  /// How many people hold this role.
  final int members;

  factory StaffRole.fromJson(Map<String, dynamic> j) => StaffRole(
        id: j.requireStr('id'),
        name: j.str('name') ?? 'Role',
        baseRole: j.str('base_role') ?? 'waiter',
        description: j.str('description'),
        permissions: Perm.clean(j.stringList('permissions')),
        members: j.integer('members'),
      );
}

/// Everything the Staff screens show (`list_staff`).
class StaffDirectory {
  const StaffDirectory({
    this.members = const <StaffMember>[],
    this.invites = const <StaffInvite>[],
    this.roles = const <StaffRole>[],
    this.callerPermissions = const <String>{},
  });

  final List<StaffMember> members;
  final List<StaffInvite> invites;
  final List<StaffRole> roles;

  /// What the person looking at the list may do: nobody can give more than this.
  final Set<String> callerPermissions;

  static StaffDirectory? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    return StaffDirectory(
      members: [for (final m in j.mapList('members')) StaffMember.fromJson(m)],
      invites: [for (final i in j.mapList('invites')) StaffInvite.fromJson(i)],
      roles: [for (final r in j.mapList('roles')) StaffRole.fromJson(r)],
      callerPermissions: Perm.clean(j.stringList('caller_permissions')).toSet(),
    );
  }

  StaffMember? member(String userId) {
    for (final m in members) {
      if (m.userId == userId) return m;
    }
    return null;
  }

  StaffRole? role(String id) {
    for (final r in roles) {
      if (r.id == id) return r;
    }
    return null;
  }
}

/// One line of the activity log: something a person did.
class ActivityRow {
  const ActivityRow({
    required this.at,
    required this.action,
    this.actorId,
    this.actorName,
    this.source = 'staff',
    this.summary,
    this.orderNo,
    this.orderId,
    this.branchId,
  });

  final DateTime at;
  final String? actorId;
  final String? actorName;

  /// `staff` (team and settings) or `order` (what happened to an order).
  final String source;
  final String action;
  final String? summary;
  final String? orderNo;
  final String? orderId;
  final String? branchId;

  factory ActivityRow.fromJson(Map<String, dynamic> j) => ActivityRow(
        at: j.date('at') ?? DateTime.now(),
        actorId: j.str('actor_id'),
        actorName: j.str('actor_name'),
        source: j.str('source') ?? 'staff',
        action: j.str('action') ?? '',
        summary: j.str('summary'),
        orderNo: j.str('order_no'),
        orderId: j.str('order_id'),
        branchId: j.str('branch_id'),
      );

  static List<ActivityRow>? tryParseList(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    return [for (final r in j.mapList('rows')) ActivityRow.fromJson(r)];
  }
}

/// The answer to a PIN check (`verify_my_pin`).
class PinResult {
  const PinResult({required this.ok, this.error, this.attemptsLeft, this.lockedUntil});

  final bool ok;

  /// `wrong`, `locked`, `no_pin` or `signed_out`.
  final String? error;
  final int? attemptsLeft;
  final DateTime? lockedUntil;

  bool get isLocked => error == 'locked';
  bool get isWrong => error == 'wrong';
  bool get noPin => error == 'no_pin';
  bool get signedOut => error == 'signed_out';

  factory PinResult.fromJson(Object? data) {
    if (data is! Map) return const PinResult(ok: false, error: 'wrong');
    final j = Map<String, dynamic>.from(data);
    return PinResult(
      ok: j.boolean('ok'),
      error: j.str('error'),
      attemptsLeft: j.intOrNull('attempts_left'),
      lockedUntil: j.date('locked_until'),
    );
  }
}
