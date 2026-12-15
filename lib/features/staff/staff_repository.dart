import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'staff_models.dart';

/// What the team screens read and change. Every rule (who may give which role,
/// who may be changed) is checked in the database; a refusal comes back as a
/// message that [friendlyError] shows.
class StaffRepository {
  StaffRepository(this._client);

  final SupabaseClient _client;

  Future<StaffDirectory> directory(String businessId) async {
    final data = await _client.rpc('list_staff', params: {'p_business_id': businessId});
    final directory = StaffDirectory.tryParse(data);
    if (directory == null) throw const AppException('You do not have access to the team of this business.');
    return directory;
  }

  Future<void> invite(
    String businessId, {
    required String email,
    String? name,
    String? phone,
    required String role,
    String? customRoleId,
    List<String> branchIds = const <String>[],
  }) async {
    await _client.rpc('invite_staff', params: {
      'p_business_id': businessId,
      'p_email': email.trim(),
      'p_full_name': _blankToNull(name),
      'p_phone': _blankToNull(phone),
      'p_role': role,
      'p_custom_role_id': customRoleId,
      'p_branch_ids': branchIds,
    });
  }

  Future<void> revokeInvite(String inviteId) async {
    await _client.rpc('revoke_staff_invite', params: {'p_invite_id': inviteId});
  }

  /// Changes only what is given. [branchIds] empty lets the person work in every
  /// branch; null leaves the branches as they are.
  Future<StaffDirectory> updateMember(
    String businessId,
    String userId, {
    String? role,
    String? customRoleId,
    List<String>? branchIds,
    bool? isActive,
    String? note,
  }) async {
    final data = await _client.rpc('update_staff_member', params: {
      'p_business_id': businessId,
      'p_user_id': userId,
      'p_role': role,
      'p_custom_role_id': customRoleId,
      'p_branch_ids': branchIds,
      'p_is_active': isActive,
      'p_note': note,
    });
    final directory = StaffDirectory.tryParse(data);
    if (directory == null) throw const AppException('The team could not be updated.');
    return directory;
  }

  /// Signs the person out of every device and removes their PIN.
  Future<void> signOutEverywhere(String businessId, String userId) async {
    await _client.rpc('revoke_staff_sessions', params: {'p_business_id': businessId, 'p_user_id': userId});
  }

  Future<void> resetPin(String businessId, String userId) async {
    await _client.rpc('reset_staff_pin', params: {'p_business_id': businessId, 'p_user_id': userId});
  }

  // ---- roles --------------------------------------------------------------------------------

  Future<void> saveRole(
    String businessId, {
    String? id,
    required String name,
    String? description,
    required String baseRole,
    required List<String> permissions,
  }) async {
    await _client.rpc('save_staff_role', params: {
      'p_business_id': businessId,
      'p_id': id,
      'p_name': name.trim(),
      'p_description': _blankToNull(description),
      'p_base_role': baseRole,
      'p_permissions': permissions,
    });
  }

  Future<void> deleteRole(String id) async {
    await _client.rpc('delete_staff_role', params: {'p_id': id});
  }

  // ---- activity -----------------------------------------------------------------------------

  Future<List<ActivityRow>> activity(
    String businessId, {
    String? actorId,
    DateTime? from,
    DateTime? to,
    int limit = 50,
    int offset = 0,
  }) async {
    final data = await _client.rpc('get_staff_activity', params: {
      'p_business_id': businessId,
      'p_actor': actorId,
      'p_from': from?.toUtc().toIso8601String(),
      'p_to': to?.toUtc().toIso8601String(),
      'p_limit': limit,
      'p_offset': offset,
    });
    final rows = ActivityRow.tryParseList(data);
    if (rows == null) throw const AppException('You do not have access to the activity log.');
    return rows;
  }

  // ---- my own PIN ---------------------------------------------------------------------------

  Future<void> setPin(String businessId, String pin) async {
    await _client.rpc('set_my_pin', params: {'p_business_id': businessId, 'p_pin': pin});
  }

  Future<PinResult> verifyPin(String businessId, String pin) async {
    final data = await _client.rpc('verify_my_pin', params: {'p_business_id': businessId, 'p_pin': pin});
    return PinResult.fromJson(data);
  }

  Future<void> clearPin(String businessId) async {
    await _client.rpc('clear_my_pin', params: {'p_business_id': businessId});
  }

  static String? _blankToNull(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

final staffRepositoryProvider = Provider<StaffRepository>(
  (ref) => StaffRepository(ref.watch(supabaseClientProvider)),
);
