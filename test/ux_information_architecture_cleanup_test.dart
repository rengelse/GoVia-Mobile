import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:govia_mobile/domain/models.dart';
import 'package:govia_mobile/features/trips/presentation/trips_screen.dart';

void main() {
  test('ongoing trips have priority over planned and historical trips', () {
    expect(defaultTripStatus({TripStatus.active: 1, TripStatus.planned: 4, TripStatus.completed: 8}), TripStatus.active);
  });

  test('initial status falls back to a populated list or planned when empty', () {
    expect(defaultTripStatus({TripStatus.planned: 2, TripStatus.completed: 1}), TripStatus.planned);
    expect(defaultTripStatus({TripStatus.completed: 1, TripStatus.archived: 1}), TripStatus.completed);
    expect(defaultTripStatus({TripStatus.archived: 1}), TripStatus.archived);
    expect(defaultTripStatus({}), TripStatus.planned);
  });

  test('legacy history uses the same list with completed initial filter', () {
    final history = File('lib/features/history/presentation/history_screen.dart').readAsStringSync();
    final trips = File('lib/features/trips/presentation/trips_screen.dart').readAsStringSync();
    expect(history, contains('TripsScreen(initialStatus: TripStatus.completed)'));
    expect(history, isNot(contains('state.trips')));
    expect(trips, contains('_selected ?? widget.initialStatus ?? defaultTripStatus(counts)'));
    expect(trips, contains('b.endDate.compareTo(a.endDate)'));
    expect(trips, contains('state.canDeleteTrip(trip)'));
  });

  test('legacy group screen opens real participants without live presence claims', () {
    final group = File('lib/features/group/presentation/group_live_screen.dart').readAsStringSync();
    final participants = File('lib/features/participants/presentation/participants_screen.dart').readAsStringSync();
    expect(group, contains('ParticipantsScreen(tripId: tripId)'));
    expect(group, isNot(contains('RouteMapCard')));
    expect(participants, contains('state.tripById(tripId)'));
    expect(participants, contains('AppRoutes.chat'));
    expect(participants, isNot(contains('p.online')));
    expect(participants, isNot(contains('snapshot-kontrakten')));
  });

  test('trip details and notifications pass explicit trip identity', () {
    final details = File('lib/features/trips/presentation/trip_detail_screen.dart').readAsStringSync();
    final notifications = File('lib/features/notifications/presentation/notifications_screen.dart').readAsStringSync();
    final offline = File('lib/features/offline/presentation/offline_screen.dart').readAsStringSync();
    expect(details, contains('AppRoutes.participants, arguments: value.id'));
    expect(details, contains('AppRoutes.offline, arguments: value.id'));
    expect(notifications, contains('AppRoutes.participants, arguments: targetTrip.id'));
    expect(notifications, contains('item.target.tripId != null && targetTrip == null'));
    expect(offline, contains('tripId == null ? state.activeTrip : state.tripById(tripId)'));
  });

  test('trip selection does not wait for chat and duplicate entrances are absent', () {
    final state = File('lib/app/app_state.dart').readAsStringSync();
    final selection = state.substring(state.indexOf('Future<void> selectTrip('), state.indexOf('Future<void> startNavigationStage('));
    final home = File('lib/features/home/presentation/map_home_widgets.dart').readAsStringSync();
    final profile = File('lib/features/profile/presentation/profile_screen.dart').readAsStringSync();
    expect(selection, isNot(contains('await refreshChat()')));
    expect(home, isNot(contains('onProfile')));
    expect(profile, isNot(contains('AppRoutes.notifications')));
  });
}
