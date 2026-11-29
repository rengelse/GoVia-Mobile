import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:govia_mobile/features/media/data/media_selection.dart';
import 'package:govia_mobile/features/media/data/shared_media_api.dart';
import 'package:govia_mobile/features/media/data/shared_media_transfers.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _RemoteFile {
  _RemoteFile(this.name, this.total);
  final String name;
  final int total;
  int offset = 0;
  bool ready = false;
}

class _QueueServer {
  _QueueServer(this.root);
  final Directory root;
  final files = <String, _RemoteFile>{};
  final reservations = <String>[];
  final completed = <String>[];
  String? rejectFile, quotaFile;
  bool online = true, wifi = true, current = true;
  void Function(String name)? afterReserve;
  int requests = 0;
  http.Response ok(Map<String, dynamic> data) => http.Response(jsonEncode({'ok': true, 'data': data}), 200);
  http.Response error(int status, String code) => http.Response(jsonEncode({'ok': false, 'error': {'code': code}}), status);

  SharedMediaTransfers controller({bool automaticRecovery = false}) => SharedMediaTransfers(automaticRecovery: automaticRecovery,owner: 'queue-owner', isCurrent: () => current,
    directory: () async => root, networkAllowed: (onlyWifi) async => online && (!onlyWifi || wifi), delay: (_) async {},
    api: SharedMediaApi(isCurrent: () => current, token: (_) async => 'test-token', clientFactory: () => MockClient(handle)));

  Future<http.Response> handle(http.Request request) async {
    requests++;
    final path = request.url.path;
    if (path.endsWith('/transfer-capabilities')) {
      return http.Response(File('test/fixtures/media_backend_v086650.json').readAsStringSync(), 200);
    }
    if (path.endsWith('/storage/quota')) return ok({'availableBytes': 1000000});
    if (path.endsWith('/assets')) {
      final draft = jsonDecode(request.body) as Map<String, dynamic>;
      final name = draft['filename'] as String;
      final id = draft['requestId'] as String;
      reservations.add(name);
      if (name == quotaFile) return error(409, 'media_quota_exceeded');
      if (name == rejectFile) return error(413, 'file_too_large');
      files.putIfAbsent(id, () => _RemoteFile(name, draft['expectedBytes'] as int));
      afterReserve?.call(name);
      return ok({'assetId': id, 'uploadMode': 'server'});
    }
    final id = request.url.pathSegments[4];
    final file = files[id]!;
    if (path.endsWith('/local-transfer')) {
      if (request.method == 'DELETE') return ok({'discarded': true});
      return ok({'offset': file.offset, 'total': file.total, 'chunkBytes': 4, 'ready': file.ready});
    }
    if (path.contains('/local-chunk/')) {
      expect(int.parse(path.split('/').last), file.offset);
      file.offset += request.bodyBytes.length;
      return ok({'offset': file.offset, 'total': file.total});
    }
    if (path.endsWith('/finalize')) {
      expect(file.offset, file.total);
      expect(file.ready, isFalse);
      file.ready = true;
      completed.add(file.name);
      return ok({'state': 'ready'});
    }
    throw StateError('Unexpected route $path');
  }
}

void main() {
  late Directory root;
  late _QueueServer server;
  late SharedMediaTransfers controller;
  late List<SelectedMedia> media;
  setUp(() {
    root = Directory.systemTemp.createTempSync('govia-queue-test');
    server = _QueueServer(root);
    controller = server.controller();
    media = [for (final name in ['first.jpg', 'second.mp4', 'third.jpg'])
      SelectedMedia(path: (File('${root.path}/$name')..writeAsBytesSync([1, 2, 3, 4, 5])).path,
        name: name, bytes: 5, isVideo: name.endsWith('.mp4'))];
  });
  tearDown(() {
    controller.dispose();
    root.deleteSync(recursive: true);
  });
  Future<bool> start({List<SelectedMedia>? selection}) => controller.start(selection ?? media,
    tripId: 'trip-a', tripName: 'Tur A', stageId: 'stage-a', wifiOnly: true);
  Future<void> waitUntil(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!done() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  test('one confirmation processes every file with distinct persistent identities', () async {
    expect(await start(), isTrue);
    expect(server.completed, ['first.jpg', 'second.mp4', 'third.jpg']);
    expect(server.files.length, 3);
    expect(controller.jobs.map((j) => j.batchId).toSet().length, 1);
    expect(controller.summary.completed, 3);
    expect(controller.summary.confirmedBytes, 15);
    expect(controller.summary.fraction, 1.0);
  });
  test('unsupported format does not block the supported files', () async {
    final unsupported = SelectedMedia(path: media[1].path, name: 'bad.mkv', bytes: 5, isVideo: true);
    await start(selection: [media.first, unsupported, media.last]);
    expect(server.completed, ['first.jpg', 'third.jpg']);
    expect(controller.jobs[1].state, 'failed');
    expect(controller.summary.failed, 1);
    expect(controller.summary.fraction, closeTo(2 / 3, 0.0001));
  });
  test('missing source does not block the other files', () async {
    File(media[1].path).deleteSync();
    await start();
    expect(server.completed, ['first.jpg', 'third.jpg']);
    expect(controller.jobs[1].state, 'failed');
    expect(controller.jobs[1].notice, contains('Kildefilen'));
  });
  test('server file-size rejection is isolated', () async {
    server.rejectFile = 'second.mp4';
    await start();
    expect(server.completed, ['first.jpg', 'third.jpg']);
    expect(controller.jobs[1].state, 'failed');
    expect(controller.jobs[1].reserveAttempted, isFalse);
  });
  test('quota rejection stops the queue until an explicit resume', () async {
    server.quotaFile = 'second.mp4';
    await start();
    expect(server.reservations, ['first.jpg', 'second.mp4']);
    expect(controller.jobs.last.state, 'queued');
    expect(controller.waitingForNetwork, isFalse);
    server.quotaFile = null;
    await controller.resumeQueue();
    expect(server.completed, ['first.jpg', 'second.mp4', 'third.jpg']);
    expect(controller.summary.completed, 3);
  });
  test('manual pause stops all remaining jobs; one resume continues the queue', () async {
    server.afterReserve = (name) {
      if (name == 'first.jpg') controller.pause();
    };
    await start();
    expect(server.reservations, ['first.jpg']);
    expect(controller.jobs.first.state, 'paused');
    final id = controller.jobs.first.id;
    server.afterReserve = null;
    await controller.resume(id);
    expect(server.completed, ['first.jpg', 'second.mp4', 'third.jpg']);
    expect(controller.jobs.first.id, id);
  });
  test('waiting for Wi-Fi resumes entire queue on foreground network event', () async {
    server.wifi = false;
    await start();
    expect(server.requests, 0);
    expect(controller.waitingForNetwork, isTrue);
    controller.networkChanged(connected: true, wifi: false);
    expect(server.requests, 0);
    server.wifi = true;
    controller.networkChanged(connected: true, wifi: true);
    await waitUntil(() => !controller.busy && controller.summary.completed == 3);
    expect(server.completed, ['first.jpg', 'second.mp4', 'third.jpg']);
  });
  test('network restores while request is unwinding; resume is not lost', () async {
    server.afterReserve = (name) {
      if (name == 'first.jpg') {
        server.afterReserve = null;
        server.wifi = false;
        controller.networkChanged(connected: true, wifi: false);
        server.wifi = true;
        controller.networkChanged(connected: true, wifi: true);
      }
    };
    await start();
    await waitUntil(() => !controller.busy && controller.summary.completed == 3);
    expect(server.completed, ['first.jpg', 'second.mp4', 'third.jpg']);
    expect(server.files.length, 3);
  });
  test('manual pause while waiting disables automatic restart', () async {
    server.wifi = false;
    await start();
    controller.pause();
    server.wifi = true;
    controller.networkChanged(connected: true, wifi: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(server.requests, 0);
    expect(controller.waitingForNetwork, isFalse);
    await controller.resumeQueue();
    expect(controller.summary.completed, 3);
  });
  test('background lifecycle does not deliberately pause a waiting queue', () async {
    server.wifi = false;
    await start();
    controller.setForeground(false);
    server.wifi = true;
    controller.networkChanged(connected: true, wifi: true);
    await waitUntil(() => !controller.busy && controller.summary.completed == 3);
    expect(server.completed, ['first.jpg', 'second.mp4', 'third.jpg']);
  });
  test('account switch prevents reconnect from starting requests', () async {
    server.wifi = false;
    await start();
    server.current = false;
    server.wifi = true;
    controller.networkChanged(connected: true, wifi: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(server.requests, 0);
  });
  test('offline accepted batch survives picker eviction and controller restart', () async {
    server.online = false;
    expect(await start(), isTrue);
    final ids = controller.jobs.map((j) => j.id).toList();
    expect(controller.jobs.every((j) => j.staged), isTrue);
    for (final item in media) { File(item.path).deleteSync(); }
    controller.dispose();
    controller = server.controller();
    await controller.load();
    expect(controller.jobs.map((j) => j.id), ids);
    server.online = true;
    await controller.resumeQueue();
    expect(controller.summary.completed, 3);
    expect(Directory('${root.path}/govia-media-transfers').listSync(recursive: true)
        .whereType<File>().where((f) => f.path.endsWith('.media')), isEmpty);
  });
  test('background lifecycle during reserve does not stop the active queue', () async {
    server.afterReserve = (_) => controller.setForeground(false);
    await start();
    expect(controller.summary.completed, 3);
  });
  test('journal preserves failed state and batch summary across reopening', () async {
    server.rejectFile = 'second.mp4';
    await start();
    controller.dispose();
    controller = server.controller();
    await controller.load();
    expect(controller.jobs[1].state, 'failed');
    expect(controller.summary.total, 3);
    expect(controller.summary.completed, 2);
    expect(controller.summary.failed, 1);
  });
  test('new completed batch excludes historical completed batches from summary', () async {
    await start(selection: [media.first]);
    await start(selection: [media.last]);
    expect(controller.jobs.length, 2);
    expect(controller.summary.total, 1);
    expect(controller.summary.completed, 1);
  });
  test('duplicate pending selection is not reserved twice', () async {
    server.wifi = false;
    await start(selection: [media.first, media.first]);
    expect(controller.jobs.length, 1);
    expect(await start(selection: [media.first]), isFalse);
    server.wifi = true;
    await controller.resumeQueue();
    expect(server.reservations, ['first.jpg']);
  });
  test('legacy journal without batch identifiers remains readable and resumable', () async {
    server.wifi = false;
    await start();
    controller.dispose();
    final journal = Directory('${root.path}/govia-media-transfers').listSync().whereType<File>().single;
    final data = jsonDecode(journal.readAsStringSync()) as Map<String, dynamic>;
    for (final row in data['jobs'] as List) {
      (row as Map).remove('batchId');
    }
    journal.writeAsStringSync(jsonEncode(data));
    controller = server.controller();
    await controller.load();
    expect(controller.loaded, isTrue);
    expect(controller.jobs.every((job) => job.batchId == job.id), isTrue);
    server.wifi = true;
    await controller.resumeQueue();
    expect(server.completed, ['first.jpg', 'second.mp4', 'third.jpg']);
  });
  test('cancelled jobs are not counted as successfully uploaded', () async {
    server.wifi = false;
    await start();
    controller.pause();
    await controller.discard(controller.jobs.first.id);
    server.wifi = true;
    await controller.resumeQueue();
    expect(controller.summary.cancelled, 1);
    expect(controller.summary.completed, 2);
    expect(controller.summary.confirmedBytes, 10);
    expect(controller.summary.totalBytes, 15);
    expect(File(media.first.path).existsSync(), isTrue);
    expect(server.completed, ['second.mp4', 'third.jpg']);
  });

  test('automatic recovery restores accepted offline queue without a resume tap', () async {
    controller.dispose();
    controller = server.controller(automaticRecovery: true);
    server.online = false;
    expect(await start(), isTrue);
    final ids = controller.jobs.map((j) => j.id).toList();
    controller.dispose();
    server.online = true;
    controller = server.controller(automaticRecovery: true);
    await controller.restoreAutomaticQueue();
    expect(controller.summary.completed, 3);
    expect(controller.jobs.map((j) => j.id), ids);
  });
  test('explicit pause is durable and is not auto-resumed on reopen', () async {
    controller.dispose();
    controller = server.controller(automaticRecovery: true);
    server.online = false;
    await start();
    controller.pause();
    await waitUntil(() => !controller.busy);
    controller.dispose();
    server.online = true;
    controller = server.controller(automaticRecovery: true);
    await controller.restoreAutomaticQueue();
    expect(server.requests, 0);
    expect(controller.automaticPending, isFalse);
  });

}
