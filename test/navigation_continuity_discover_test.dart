import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('discover uses horizontal route carousels without nearby truncation', () {
    final source = File('lib/features/discover/presentation/discover_screen.dart').readAsStringSync();
    expect(source, contains('scrollDirection: Axis.horizontal'));
    expect(source, contains('class _RouteCarousel'));
    expect(source, isNot(contains('_nearby(routes).take(10)')));
  });

  test('own trips can be deleted through owner-scoped trip repository', () {
    final state = File('lib/app/app_state.dart').readAsStringSync();
    final screen = File('lib/features/trips/presentation/trips_screen.dart').readAsStringSync();
    expect(state, contains("api.domainForSession('trip', 'delete'"));
    expect(state, contains("'ownerId': user.id"));
    expect(state, contains('Bare tureier kan slette denne turen.'));
    expect(screen, contains('Slett tur'));
  });


}
