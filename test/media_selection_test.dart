import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:govia_mobile/core/theme/govia_theme.dart';
import 'package:govia_mobile/features/media/data/media_selection.dart';
import 'package:govia_mobile/features/media/presentation/media_upload_screen.dart';

// Keep widget tests deterministic under Flutter's fake clock. Real asynchronous
// file length is tested separately above the widget layer.
class _TestFile extends XFile {
  _TestFile(super.path);

  @override
  Future<int> length() async => File(path).lengthSync();
}

class _Source implements MediaSelectionSource {
  List<XFile> files = [];
  Completer<List<XFile>>? pending;
  XFile? capture;
  bool? recordedVideo;
  bool failSave = false;
  bool failGallery = false;

  @override
  Future<List<XFile>> gallery() async {
    if (failGallery) throw StateError('picker error');
    return pending == null ? files : await pending!.future;
  }

  @override
  Future<XFile?> camera({required bool video}) async {
    recordedVideo = video;
    if (failSave) throw MediaCaptureSaveException(capture!, video: video);
    return capture;
  }

  @override
  Future<Uint8List?> thumbnail(String path) async => null;
}

void main() {
  late Directory directory;
  late File photo;
  late File video;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('govia-media-selection-test');
    photo = File('${directory.path}/photo.jpg')..writeAsBytesSync([1, 2, 3]);
    video = File('${directory.path}/video.mp4');
    final handle = video.openSync(mode: FileMode.write);
    handle.truncateSync(1024 * 1024 * 128);
    handle.closeSync();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Widget app(_Source source, {bool Function()? current}) => MaterialApp(
    theme: buildGoViaTheme(brightness: Brightness.dark),
    home: MediaUploadScreen(selectionSource: source, isCurrent: current,
      loadTrips: () async => [], loadStages: (_) async => []),
  );

  test('large video is described by length without loading bytes', () async {
    final selected = await SelectedMedia.fromFile(XFile(video.path));
    expect(selected.isVideo, isTrue);
    expect(selected.bytes, 128 * 1024 * 1024);
    expect(mediaSize(selected.bytes), '128,0 MiB');
    expect((await SelectedMedia.fromFile(XFile(photo.path))).isVideo, isFalse);
    expect(mediaSize(3), '3 B');
  });

  test('unreadable, empty and unsupported files are rejected', () async {
    final empty = await File('${directory.path}/empty.mp4').create();
    final unknown = await File('${directory.path}/document.txt').writeAsString('test');
    await expectLater(SelectedMedia.fromFile(XFile(empty.path)), throwsFormatException);
    await expectLater(SelectedMedia.fromFile(XFile(unknown.path)), throwsFormatException);
    await expectLater(SelectedMedia.fromFile(XFile('${directory.path}/missing.jpg')), throwsA(isA<FileSystemException>()));
  });

  testWidgets('mixed selection, exact-path duplicates and removal preserve files', (tester) async {
    final source = _Source()..files = [_TestFile(photo.path), _TestFile(video.path), _TestFile(video.path)];
    await tester.pumpWidget(app(source));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Galleri'));
    await tester.pumpAndSettle();
    expect(find.text('2 valgte filer · 128,0 MiB'), findsOneWidget);
    await tester.scrollUntilVisible(find.byTooltip('Fjern video.mp4'), 100);
    await tester.tap(find.byTooltip('Fjern video.mp4'));
    await tester.pumpAndSettle();
    expect(find.text('1 valgt fil · 3 B'), findsOneWidget);
    await tester.ensureVisible(find.text('Fjern alle'));
    await tester.tap(find.text('Fjern alle'));
    await tester.pumpAndSettle();
    expect(find.text('0 valgte filer'), findsOneWidget);
    expect(photo.existsSync(), isTrue);
    expect(video.lengthSync(), 128 * 1024 * 1024);
  });

  testWidgets('camera video choice and gallery-save failure are explicit', (tester) async {
    final source = _Source()..capture = _TestFile(video.path)..failSave = true;
    await tester.pumpWidget(app(source));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kamera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ta opp video'));
    await tester.pumpAndSettle();
    expect(source.recordedVideo, isTrue);
    expect(find.text('1 valgt fil · 128,0 MiB'), findsOneWidget);
    expect(find.textContaining('kunne ikke lagres i galleriet'), findsOneWidget);
    expect(video.existsSync(), isTrue);
  });

  testWidgets('camera photo adds a file without enabling upload', (tester) async {
    final source = _Source()..capture = _TestFile(photo.path);
    await tester.pumpWidget(app(source));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kamera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ta bilde'));
    await tester.pumpAndSettle();
    expect(source.recordedVideo, isFalse);
    expect(find.text('1 valgt fil · 3 B'), findsOneWidget);
    final upload = find.ancestor(of: find.text('Start opplasting'), matching: find.byWidgetPredicate((widget) => widget is FilledButton));
    // The upload button is lazily built below the destination and selection.
    // Target the single vertical workspace.
    final workspaceScroll = find.byWidgetPredicate((widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down);
    expect(workspaceScroll, findsOneWidget);
    await tester.scrollUntilVisible(upload, 150, scrollable: workspaceScroll);
    expect(upload, findsOneWidget);
    expect(tester.widget<FilledButton>(upload).onPressed, isNull);
    expect(photo.existsSync(), isTrue);
  });

  testWidgets('picker cancellation and failure leave selection empty', (tester) async {
    final source = _Source();
    await tester.pumpWidget(app(source));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Galleri'));
    await tester.pumpAndSettle();
    expect(find.text('0 valgte filer'), findsOneWidget);
    source.failGallery = true;
    await tester.tap(find.text('Galleri'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Kunne ikke velge medier'), findsOneWidget);
    expect(find.text('0 valgte filer'), findsOneWidget);
  });

  testWidgets('late picker response cannot populate a disposed workspace', (tester) async {
    final source = _Source()..pending = Completer<List<XFile>>();
    await tester.pumpWidget(app(source));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Galleri'));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: Text('Signed out')));
    source.pending!.complete([XFile(photo.path)]);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Signed out'), findsOneWidget);
  });

  testWidgets('late picker response is discarded when session changes', (tester) async {
    var current = true;
    final source = _Source()..pending = Completer<List<XFile>>();
    await tester.pumpWidget(app(source, current: () => current));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Galleri'));
    await tester.pump();
    current = false;
    source.pending!.complete([XFile(photo.path)]);
    await tester.pump();
    expect(find.text('0 valgte filer'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
