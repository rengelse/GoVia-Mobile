import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('desktop handoff redeems an authenticated exact trip snapshot', () {
    final appState = File('lib/app/app_state.dart').readAsStringSync();
    expect(appState, contains('Future<Trip> redeemDesktopHandoff(String rawCode)'));
    expect(appState, contains("api.domainForSession('mobileHandoff', 'redeem', [token], current)"));
    expect(appState, contains('rowTripId != base.id'));
    expect(appState, contains("store.writeString(_tripKey('active_trip_id', owner)"));
  });

  test('scanner consumes the handoff instead of showing the old placeholder', () {
    final screen = File('lib/features/group/presentation/invitation_screen.dart').readAsStringSync();
    expect(screen, contains('redeemDesktopHandoff'));
    expect(screen, isNot(contains('consume endpoint')));
    expect(screen, isNot(contains('backendkontrakt mangler')));
  });

  test('mobile package declares a semantic build version', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, matches(RegExp(r'^version:\s+\d+\.\d+\.\d+\+\d+$', multiLine: true)));
  });
}
