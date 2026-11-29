import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:govia_mobile/app/app_state.dart';
import 'package:govia_mobile/core/network/api_client.dart';
import 'package:govia_mobile/core/storage/local_store.dart';
import 'package:govia_mobile/core/storage/trip_storage_scope.dart';
import 'package:govia_mobile/domain/models.dart';
import 'package:govia_mobile/features/auth/auth_service.dart';
import 'package:govia_mobile/features/trips/trip_access.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _AuthEvent extends Fake implements AuthState {}

class _Auth extends Fake implements AuthService {
  String? uid = 'alice';
  final changes = StreamController<AuthState>.broadcast(sync: true);
  @override
  User? get user => uid == null ? null : User(id: uid!, appMetadata: const {}, userMetadata: const {}, aud: 'authenticated', createdAt: '2026-01-01T00:00:00Z');
  @override
  bool get signedIn => uid != null;
  @override
  bool get configured => true;
  @override
  Stream<AuthState>? get authChanges => changes.stream;
  @override
  Future<String?> accessToken() async => uid == null ? null : 'token-$uid';
  @override
  Future<List<Map<String, dynamic>>> listPlatformOperationsNotices({int limit = 50}) async => [];
  @override
  Future<List<Map<String, dynamic>>> listOwnOperationsNoticeStates() async => [];
  @override
  Future<List<Map<String, dynamic>>> listTripNotifications({int limit = 250}) async => [];
  @override
  Future<void> subscribeTripNotifications(void Function(Map<String, dynamic>) onRow) async {}
  @override
  Future<void> stopTripNotificationRealtime() async {}
  void change(String? next) {
    uid = next;
    changes.add(_AuthEvent());
  }
}

Map<String, dynamic> row(String id, String owner) => {'id': id, 'ownerId': owner, 'name': id, 'status': 'Planlagt', 'startDate': '2026-06-01', 'endDate': '2026-06-02'};
Map<String, dynamic> member(String trip, String user, String status, {String role = 'participant'}) => {'tripId': trip, 'userId': user, 'status': status, 'role': role};
http.Response ok(Object? data) => http.Response(jsonEncode({'ok': true, 'data': data}), 200);

Trip draft(String id, {String owner = '', bool localOnly = false}) => Trip(id: id, name: id, startDate: DateTime(2026, 6, 1), endDate: DateTime(2026, 6, 2), start: 'A', end: 'B', status: TripStatus.planned, ownerId: owner, localOnly: localOnly);

class _Backend {
  List<Map<String, dynamic>> trips = [row('owned', 'alice'), row('joined', 'bob'), row('admin-only', 'bob'), row('invited', 'bob')];
  List<Map<String, dynamic>> memberships = [member('joined', 'alice', 'Bekreftet'), member('invited', 'alice', 'Invitert')];
  bool denyDelete = false;
  int deleteCalls = 0;
  Completer<void>? started;
  Completer<http.Response>? delayedList;

  Future<http.Response> call(http.Request request) async {
    final path = request.url.path;
    final args = (jsonDecode(request.body) as Map)['args'] as List;
    if (path.endsWith('/profile/getById')) return ok({'id': args.first, 'display_name': 'Name ${args.first}'});
    if (path.endsWith('/trip/listForUser')) {
      final delayed = delayedList;
      if (delayed != null) {
        delayedList = null;
        started?.complete();
        return delayed.future;
      }
      return ok(trips);
    }
    if (path.endsWith('/membership/listForUser')) return ok(memberships);
    if (path.endsWith('/membership/listForTrip')) {
      final id = args.first;
      return ok(id == 'owned' ? [member('owned', 'alice', 'active', role: 'owner'), member('owned', 'bob', 'active'), member('owned', 'bob', 'Bekreftet'), member('owned', 'eve', 'invited')] : memberships.where((m) => m['tripId'] == id).toList());
    }
    if (path.endsWith('/stage/listForTrip')) return ok([]);
    if (path.endsWith('/trip/delete')) {
      deleteCalls++;
      expect(args.single['ownerId'], 'alice');
      if (denyDelete) return ok(false);
      trips.removeWhere((trip) => trip['id'] == args.single['id']);
      return ok(true);
    }
    if (path.endsWith('/chat/ensureTrip')) return ok('chat');
    if (path.endsWith('/chat/listMessages') || path.endsWith('/chat/listReactions')) return ok([]);
    throw StateError('Unexpected request: $path');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('personal list excludes administrator-only, invited and banned rows', () {
    final rows = [row('owned', 'alice'), row('joined', 'bob'), row('admin', 'bob'), row('invited', 'bob'), row('banned', 'bob')];
    final memberships = [member('joined', 'alice', 'Bekreftet'), member('invited', 'alice', 'Invitert'), member('banned', 'alice', 'Utestengt'), member('admin', 'eve', 'active')];
    expect(personalTripRows('alice', rows, memberships).map(tripRowId), ['owned', 'joined']);
  });

  test('nested membership trip may fill missing listing but cannot replace a current row', () {
    final nested = {...member('shared', 'alice', 'active'), 'trip': row('shared', 'bob')};
    expect(personalTripRows('alice', [], [nested]).single['ownerId'], 'bob');
    expect(personalTripRows('alice', [row('shared', 'carol')], [nested]).single['ownerId'], 'carol');
  });

  test('participant count includes owner once, excludes inactive or unrelated rows', () {
    final roles = activeTripRoles('trip', 'alice', [member('trip', 'alice', 'active'), member('trip', 'bob', 'Bekreftet'), member('trip', 'bob', 'active'), member('trip', 'eve', 'Invitert'), member('other', 'carol', 'active')]);
    expect(roles, {'alice': 'owner', 'bob': 'member'});
  });

  test('only verified owner may delete, regardless of membership or local origin', () {
    expect(canDeleteOwnedTrip(draft('x', owner: 'alice'), 'alice'), isTrue);
    expect(canDeleteOwnedTrip(draft('x', owner: 'alice', localOnly: true), 'alice'), isTrue);
    expect(canDeleteOwnedTrip(draft('x', owner: 'bob'), 'alice'), isFalse);
    expect(canDeleteOwnedTrip(draft('x'), 'alice'), isFalse);
    expect(canDeleteOwnedTrip(draft('x'), null), isFalse);
  });

  test('storage keys are account-specific and local origin is not inferred from empty owner', () {
    expect(tripStorageKey('alice', 'local_trip_snapshots'), isNot(tripStorageKey('bob', 'local_trip_snapshots')));
    expect(isLegacyLocalTripId('mobile-trip-123'), isTrue);
    expect(isLegacyLocalTripId('server-123'), isFalse);
    expect(draft('server-123').localOnly, isFalse);
  });

  test('session change during token acquisition prevents request dispatch', () async {
    final token = Completer<String?>();
    var current = true;
    final api = ApiClient(accessTokenProvider: () => token.future, client: MockClient((_) async => throw StateError('Must not dispatch')));
    final pending = api.domainForSession('trip', 'delete', [], () => current);
    current = false;
    token.complete('token-other-user');
    await expectLater(pending, throwsA(isA<ApiException>().having((error) => error.code, 'code', 'session_changed')));
  });

  Future<AppState> stateFor(_Auth auth, _Backend backend, {Map<String, Object> initial = const {}}) async {
    SharedPreferences.setMockInitialValues(initial);
    final state = AppState(auth: auth, api: ApiClient(accessTokenProvider: auth.accessToken, client: MockClient(backend.call)), store: await LocalStore.create());
    addTearDown(() async {
      state.dispose();
      await auth.changes.close();
    });
    await state.initialize();
    return state;
  }

  test('refresh hydrates actual participants and media selector matches personal trips', () async {
    final auth = _Auth();
    final backend = _Backend();
    final state = await stateFor(auth, backend);
    expect(state.trips.map((t) => t.id), unorderedEquals(['owned', 'joined']));
    final owned = state.trips.singleWhere((t) => t.id == 'owned');
    expect(owned.participants.map((p) => p.name), unorderedEquals(['Name alice', 'Name bob']));
    expect(owned.participants.length, 2);
    expect(state.canDeleteTrip(owned), isTrue);
    expect(state.canDeleteTrip(state.trips.singleWhere((t) => t.id == 'joined')), isFalse);
    expect((await state.loadMediaWorkspaceTrips('alice')).map((t) => t.id), unorderedEquals(['owned', 'joined']));
  });

  test('a rejected delete retains the owned trip and a confirmed delete removes it', () async {
    final backend = _Backend();
    final state = await stateFor(_Auth(), backend);
    final owned = state.trips.singleWhere((t) => t.id == 'owned');
    backend.denyDelete = true;
    await expectLater(state.deleteOwnTrip(owned), throwsStateError);
    expect(state.trips.any((t) => t.id == 'owned'), isTrue);
    backend.denyDelete = false;
    await state.deleteOwnTrip(owned);
    // Even a subsequent stale backend list must not revive a deleted UUID.
    backend.trips.add(row('owned', 'alice'));
    await state.refreshCloud();
    expect(state.trips.any((t) => t.id == 'owned'), isFalse);
    expect(state.store.readJson(tripStorageKey('alice', 'deleted_trip_ids'))?['owned'], isTrue);
    expect(backend.deleteCalls, 2);
  });

  test('a delayed list cannot restore a deleted trip', () async {
    final backend = _Backend();
    final state = await stateFor(_Auth(), backend);
    final owned = state.trips.singleWhere((t) => t.id == 'owned');
    final delayed = Completer<http.Response>();
    backend.delayedList = delayed;
    backend.started = Completer<void>();
    final refresh = state.refreshCloud();
    await backend.started!.future;
    await state.deleteOwnTrip(owned);
    delayed.complete(ok([row('owned', 'alice')]));
    await refresh;
    expect(state.trips.any((t) => t.id == 'owned'), isFalse);
  });

  test('local trip is account-bound, deletes without server mutation, legacy data preserved', () async {
    final backend = _Backend();
    final auth = _Auth();
    final legacy = jsonEncode({'mobile-trip-legacy': {'id': 'mobile-trip-legacy', 'ownerId': '', 'name': 'legacy'}});
    final state = await stateFor(auth, backend, initial: {'local_trip_snapshots': legacy});
    expect(state.trips.any((t) => t.id == 'mobile-trip-legacy'), isFalse);
    expect(state.store.readJson('local_trip_snapshots')?['mobile-trip-legacy'], isNotNull);
    await state.addLocalTrip(draft('mobile-trip-new'));
    final local = state.trips.singleWhere((t) => t.id == 'mobile-trip-new');
    expect(local.ownerId, 'alice');
    expect(local.localOnly, isTrue);
    auth.change('bob');
    expect(state.trips.any((t) => t.id == local.id), isFalse);
    auth.change('alice');
    expect(state.trips.any((t) => t.id == local.id), isTrue);
    await state.deleteOwnTrip(local);
    expect(backend.deleteCalls, 0);
    expect(state.trips.any((t) => t.id == local.id), isFalse);
  });

  test('revoked membership is removed on the next successful authoritative refresh', () async {
    final backend = _Backend();
    final state = await stateFor(_Auth(), backend);
    expect(state.trips.any((t) => t.id == 'joined'), isTrue);
    backend.memberships.clear();
    await state.refreshCloud();
    expect(state.trips.any((t) => t.id == 'joined'), isFalse);
  });

  test('old account refresh cannot populate another account', () async {
    final backend = _Backend();
    final auth = _Auth();
    final state = await stateFor(auth, backend);
    final delayed = Completer<http.Response>();
    backend.delayedList = delayed;
    backend.started = Completer<void>();
    final refresh = state.refreshCloud();
    await backend.started!.future;
    auth.change('bob');
    delayed.complete(ok([row('owned', 'alice')]));
    await refresh;
    expect(state.trips, isEmpty);
    expect(state.activeTrip, isNull);
  });

  test('verified legacy local draft migrates once and deletion survives reinitialization', () async {
    final id = 'mobile-trip-owned-legacy';
    final legacy = jsonEncode({id: {'id': id, 'ownerId': 'alice', 'name': 'legacy', 'status': 'planned'}});
    final backend = _Backend();
    final state = await stateFor(_Auth(), backend, initial: {'local_trip_snapshots': legacy});
    final migrated = state.trips.singleWhere((t) => t.id == id);
    expect(migrated.localOnly, isTrue);
    expect(migrated.ownerId, 'alice');
    await state.deleteOwnTrip(migrated);
    await state.initialize();
    expect(state.trips.any((t) => t.id == id), isFalse);
    expect(state.store.readJson('local_trip_snapshots')?[id], isNotNull);
    expect(backend.deleteCalls, 0);
  });

  test('manual download survives omission, failed update and account switch', () async {
    final backend = _Backend();
    final auth = _Auth();
    final state = await stateFor(auth, backend);
    await state.downloadCompleteTrip('owned');
    final saved = state.tripDownloadedAt('owned');
    expect(saved, isNotNull);
    backend.trips.removeWhere((row) => row['id'] == 'owned');
    await state.refreshCloud();
    expect(state.tripById('owned'), isNull);
    expect(state.downloadedTrips.single.id, 'owned');
    await expectLater(state.downloadCompleteTrip('owned'), throwsStateError);
    expect(state.tripDownloadedAt('owned'), saved);
    auth.change('bob');
    expect(state.downloadedTrips, isEmpty);
    auth.change('alice');
    expect(state.downloadedTrips.single.id, 'owned');
    await state.removeDownloadedTrip('owned');
    expect(state.downloadedTrips, isEmpty);
    expect(backend.deleteCalls, 0);
  });

  test('local download does not delete the original trip on removal', () async {
    final backend = _Backend();
    final state = await stateFor(_Auth(), backend);
    await state.addLocalTrip(draft('mobile-trip-download'));
    await state.downloadCompleteTrip('mobile-trip-download');
    expect(state.downloadedTrips.single.id, 'mobile-trip-download');
    await state.removeDownloadedTrip('mobile-trip-download');
    expect(state.tripById('mobile-trip-download'), isNotNull);
    expect(backend.deleteCalls, 0);
  });

}
