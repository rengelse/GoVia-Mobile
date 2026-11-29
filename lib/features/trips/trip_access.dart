import '../../domain/models.dart';

String tripRowId(Map<String, dynamic> row) => (row['id'] ?? row['trip_id'] ?? '').toString().trim();
String tripOwnerId(Map<String, dynamic> row) => (row['ownerId'] ?? row['owner_id'] ?? '').toString().trim();
String membershipTripId(Map<String, dynamic> row) => (row['tripId'] ?? row['trip_id'] ?? '').toString().trim();
String membershipUserId(Map<String, dynamic> row) => (row['userId'] ?? row['user_id'] ?? '').toString().trim();
bool activeMembership(Map<String, dynamic> row) => const {'active', 'bekreftet'}.contains((row['remoteStatus'] ?? row['status'] ?? '').toString().trim().toLowerCase());

/// Read permission (e.g. system administrator) is not trip membership.
List<Map<String, dynamic>> personalTripRows(String userId, List<Map<String, dynamic>> rows, List<Map<String, dynamic>> memberships) {
  final activeIds = <String>{
    for (final row in memberships)
      if (membershipUserId(row) == userId && activeMembership(row)) membershipTripId(row),
  }..remove('');
  final byId = <String, Map<String, dynamic>>{};
  for (final row in rows) {
    final id = tripRowId(row);
    if (id.isNotEmpty && (tripOwnerId(row) == userId || activeIds.contains(id))) {
      byId[id] = row;
    }
  }
  // MembershipRepository includes the nested trip, even if a general trip
  // listing is incomplete. Prefer the primary trip row for the same ID.
  for (final membership in memberships) {
    final id = membershipTripId(membership);
    final nested = membership['trip'];
    if (activeIds.contains(id) && membershipUserId(membership) == userId && activeMembership(membership) && nested is Map) {
      final row = Map<String, dynamic>.from(nested);
      if (tripRowId(row) == id) {
        byId.putIfAbsent(id, () => row);
      }
    }
  }
  return byId.values.toList(growable: false);
}

/// Owner is a participant by ownership; duplicate owner membership is counted once.
Map<String, String> activeTripRoles(String tripId, String ownerId, List<Map<String, dynamic>> rows) {
  final roles = <String, String>{};
  for (final row in rows) {
    final uid = membershipUserId(row);
    if (membershipTripId(row) == tripId && uid.isNotEmpty && activeMembership(row)) {
      roles[uid] = uid == ownerId ? 'owner' : 'member';
    }
  }
  if (ownerId.isNotEmpty) {
    roles[ownerId] = 'owner';
  }
  return roles;
}

bool canDeleteOwnedTrip(Trip trip, String? userId) => userId != null && userId.isNotEmpty && trip.ownerId == userId;
