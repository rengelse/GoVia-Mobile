import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:govia_mobile/app/app_routes.dart';
import 'package:govia_mobile/core/theme/govia_theme.dart';
import 'package:govia_mobile/domain/models.dart';
import 'package:govia_mobile/features/media/presentation/media_cloud_accounts_screen.dart';
import 'package:govia_mobile/features/media/presentation/media_transfers_screen.dart';
import 'package:govia_mobile/features/media/presentation/media_upload_screen.dart';

const stageA = Stage(id: 'stage-a', day: 1, order: 0, start: 'A', end: 'B', transport: StageTransport.walking, name: 'Etappe A');
const stageB = Stage(id: 'stage-b', day: 1, order: 0, start: 'C', end: 'D', transport: StageTransport.walking, name: 'Etappe B');
Trip trip(String id, Stage stage) => Trip(id: id, name: 'Tur $id', startDate: DateTime(2027), endDate: DateTime(2027), start: stage.start, end: stage.end, status: TripStatus.planned, stages: [stage]);

Widget app(Widget page, {Brightness brightness = Brightness.dark}) => MaterialApp(
  theme: buildGoViaTheme(brightness: brightness),
  home: page,
  routes: {
    AppRoutes.mediaCloudAccounts: (_) => const MediaCloudAccountsScreen(),
    AppRoutes.mediaTransfers: (_) => const MediaTransfersScreen(),
  },
);

void main() {
  final a = trip('A', stageA);
  final b = trip('B', stageB);
  Widget upload({MediaUploadArgs args = const MediaUploadArgs(), Future<List<Stage>> Function(String)? loadStages}) => MediaUploadScreen(
    args: args, loadTrips: () async => [a, b], loadStages: loadStages ?? (id) async => id == 'A' ? [stageA] : [stageB]);

  test('stage parent must be unique', () {
    expect(MediaUploadArgs.forStage(stageA.id, [a, b]).tripId, 'A');
    expect(MediaUploadArgs.forStage(stageA.id, [a, trip('C', stageA)]).tripId, isNull);
    expect(MediaUploadArgs.forStage('unknown', [a]).tripId, isNull);
  });

  test('all agreed entry points use the same workspace; shell stays untouched', () {
    for (final path in ['new_trip/presentation/new_trip_screen.dart', 'trips/presentation/trip_detail_screen.dart', 'trips/presentation/stage_detail_screen.dart']) {
      expect(File('lib/features/$path').readAsStringSync(), contains('AppRoutes.mediaUpload'));
    }
    expect(File('lib/features/profile/presentation/profile_screen.dart').readAsStringSync(), contains('AppRoutes.mediaCloudAccounts'));
    expect(File('lib/app/shell_screen.dart').readAsStringSync(), isNot(contains('mediaUpload')));
  });

  testWidgets('shortcut selects verified trip and stage; upload stays disabled', (tester) async {
    await tester.pumpWidget(app(upload(args: const MediaUploadArgs(tripId: 'A', stageId: 'stage-a'))));
    await tester.pumpAndSettle();
    final stageField = find.byWidgetPredicate((widget) => widget is DropdownButtonFormField<String> && widget.initialValue == 'stage-a');
    await tester.scrollUntilVisible(stageField, 150);
    expect(stageField, findsOneWidget);
    expect(find.byWidgetPredicate((widget) => widget is DropdownButtonFormField<String> && widget.initialValue == 'A'), findsOneWidget);
    final uploadButton = find.ancestor(of: find.text('Start opplasting'), matching: find.byWidgetPredicate((widget) => widget is FilledButton));
    await tester.scrollUntilVisible(uploadButton, 150);
    expect(tester.widget<FilledButton>(uploadButton).onPressed, isNull);
  });

  testWidgets('unknown trip is not preselected', (tester) async {
    await tester.pumpWidget(app(upload(args: const MediaUploadArgs(tripId: 'other', stageId: 'stage-a'))));
    await tester.pumpAndSettle();
    expect(find.text('Velg tur'), findsOneWidget);
    expect(find.text('Etappe A'), findsNothing);
  });

  testWidgets('late stage response cannot replace a newer trip selection', (tester) async {
    final pending = Completer<List<Stage>>();
    await tester.pumpWidget(app(upload(args: const MediaUploadArgs(tripId: 'A'),
      loadStages: (id) => id == 'A' ? pending.future : Future.value([stageB]))));
    await tester.pump();
    final field = find.byType(DropdownButtonFormField<String>).first;
    await tester.ensureVisible(field);
    tester.widget<DropdownButtonFormField<String>>(field).onChanged!('B');
    await tester.pumpAndSettle();
    pending.complete([stageA]);
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is DropdownButtonFormField<String> && widget.initialValue == 'B'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Hele turen'), 150);
    final stageField = tester.widget<DropdownButtonFormField<String>>(find.byType(DropdownButtonFormField<String>).last);
    expect(stageField.initialValue, '');
    expect(find.text('Etappe A'), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets('private and transfer screens support $brightness on narrow display', (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(app(upload(), brightness: brightness));
      await tester.pumpAndSettle();
      final privateOption = find.byKey(const ValueKey('privateCloud'));
      await tester.ensureVisible(privateOption);
      await tester.tap(privateOption);
      await tester.pumpAndSettle();
      final cloud = find.ancestor(of: find.text('Skykontoer'), matching: find.byWidgetPredicate((widget) => widget is OutlinedButton));
      await tester.scrollUntilVisible(cloud, 150);
      await tester.tap(cloud);
      await tester.pumpAndSettle();
      expect(find.text('Dropbox'), findsOneWidget);
      expect(find.text('Google Drive'), findsOneWidget);
      expect(find.text('OneDrive'), findsOneWidget);
      expect(find.text('Tilkobling ikke tilgjengelig ennå'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Overføringer'));
      await tester.pumpAndSettle();
      expect(find.text('Ingen pågående overføringer'), findsOneWidget);
      expect(find.text('Ingen fullførte overføringer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
