import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:govia_mobile/core/network/api_client.dart';
import 'package:govia_mobile/features/media/data/media_selection.dart';
import 'package:govia_mobile/features/media/data/shared_media_api.dart';
import 'package:govia_mobile/features/media/data/shared_media_transfers.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const asset = '12345678-1234-4234-8234-123456789abc';
const prefix = '/api/v1/media';

class FakeMediaServer {
  FakeMediaServer(this.root, this.source, {this.chunk = 4 * 1024 * 1024});
  final Directory root;
  final File source;
  final int chunk;
  String? identity;
  int? knownTotal;
  int verificationReads = 0;
  int offset = 0, reserves = 0, finalizations = 0, requests = 0, quota = 100 * 1024 * 1024;
  bool ready = false, verifying = false, loseReserve = false, loseChunk = false, loseFinalize = false;
  bool deny = false, cancelled = false, failChunk = false, failStatusAfterFinalize = false;
  bool wifi = true;
  String owner = 'user-a';
  final sent = <int>[];
  final calls = <String>[];
  Map<String, dynamic>? reservation;
  http.Response ok(Map<String, dynamic> data) => http.Response(jsonEncode({'ok': true, 'data': data}), 200);
  http.Response err(int status, String code) => http.Response(jsonEncode({'ok': false, 'error': {'code': code}}), status);
  SharedMediaTransfers controller({String account = 'user-a'}) {
    bool current() => owner == account;
    return SharedMediaTransfers(owner: account, isCurrent: current, directory: () async => root,
      networkAllowed: (onlyWifi) async => !onlyWifi || wifi,
      delay: (_) async {}, api: SharedMediaApi(isCurrent: current, token: (_) async => 'token-$account',
        clientFactory: () => MockClient(handle)));
  }
  Future<http.Response> handle(http.Request request) async {
    requests++;
    expect(request.headers['authorization'], 'Bearer token-$owner');
    expect(request.headers['x-govia-client'], 'mobile');
    final path = request.url.path;
    calls.add('${request.method} $path');
    if (path == '$prefix/transfer-capabilities') {
      return http.Response(File('test/fixtures/media_backend_v086650.json').readAsStringSync(), 200);
    }
    if (path == '$prefix/storage/quota') return ok({'availableBytes': quota});
    if (deny) return err(403, 'trip_membership_required');
    if (path == '$prefix/assets' && request.method == 'POST') {
      reserves++;
      if (quota < source.lengthSync()) return err(409, 'media_quota_exceeded');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final id = body['requestId'] as String;
      final dir = Directory('${root.path}/govia-media-transfers');
      final journal = dir.listSync().whereType<File>().singleWhere((f) => f.path.endsWith('.json'));
      final persisted = jsonDecode(journal.readAsStringSync()) as Map;
      expect((persisted['jobs'] as List).any((j) => j['id'] == id && j['reserveAttempted'] == true && j['digest'] != null), isTrue);
      if (identity != null) expect(id, identity);
      identity = id;
      reservation = body;
      if (loseReserve) { loseReserve = false; throw http.ClientException('lost reserve response'); }
      return ok({'assetId': asset, 'uploadMode': chunk == 4 * 1024 * 1024 ? 'server' : 'tus'});
    }
    if (path.endsWith('/local-transfer')) {
      if (request.method == 'DELETE') { cancelled = true; return ok({'discarded': true}); }
      if (failStatusAfterFinalize && finalizations > 0) { failStatusAfterFinalize = false; return err(503, 'storage_unavailable'); }
      if (verifying && verificationReads++ == 0) return ok({'offset': offset, 'total': knownTotal ?? source.lengthSync(), 'chunkBytes': chunk, 'verifying': true});
      if (verifying) { verifying = false; ready = true; }
      return ok({'offset': offset, 'total': knownTotal ?? source.lengthSync(), if (!ready) 'chunkBytes': chunk, 'ready': ready});
    }
    if (path.contains('/local-chunk/')) {
      if (failChunk) return err(403, 'media_forbidden');
      final pos = int.parse(path.split('/').last);
      expect(request.method, 'PUT');
      expect(request.headers['content-type'], 'application/octet-stream');
      expect(pos, offset);
      final length = request.bodyBytes.length;
      expect(length, request.contentLength);
      expect(length, lessThanOrEqualTo(chunk));
      final handle = source.openSync();
      handle.setPositionSync(pos);
      expect(request.bodyBytes, handle.readSync(length));
      handle.closeSync();
      sent.add(length);
      offset += length;
      if (loseChunk) { loseChunk = false; throw http.ClientException('lost chunk acknowledgement'); }
      return ok({'offset': offset, 'total': source.lengthSync()});
    }
    if (path.endsWith('/finalize')) {
      finalizations++;
      expect(offset, source.lengthSync());
      expect((jsonDecode(request.body) as Map)['sha256'], (await sha256.bind(source.openRead()).first).toString());
      if (chunk == 4 * 1024 * 1024) { ready = true; } else { verifying = true; }
      if (loseFinalize) { loseFinalize = false; throw http.ClientException('lost final acknowledgement'); }
      return ok({'verifying': verifying, if (ready) 'state': 'ready'});
    }
    throw StateError('Unexpected route: $path');
  }
}

void main() {
  late Directory root;
  late File source;
  late SelectedMedia media;
  setUp(() {
    root = Directory.systemTemp.createTempSync('govia-shared-media-test');
    source = File('${root.path}/ride.mp4');
    final handle = source.openSync(mode: FileMode.write);
    handle.truncateSync(6 * 1024 * 1024 + 17);
    handle.closeSync();
    media = SelectedMedia(path: source.path, name: 'ride.mp4', bytes: source.lengthSync(), isVideo: true);
  });
  tearDown(() => root.deleteSync(recursive: true));
  Future<bool> start(SharedMediaTransfers controller) => controller.start([media], tripId: 'trip-a', tripName: 'Tur A', stageId: 'stage-b', wifiOnly: true);

  for (final size in [4, 6]) {
    test('$size MiB provider blocks, lost chunk and finalize acknowledgement, verified ready', () async {
      final server = FakeMediaServer(root, source, chunk: size * 1024 * 1024)..loseChunk = true..loseFinalize = true;
      final controller = server.controller();
      addTearDown(controller.dispose);
      expect(await start(controller), isTrue);
      expect(controller.jobs.single.state, 'complete');
      expect(server.reserves, 1);
      expect(server.finalizations, 1);
      expect(server.sent.reduce((a, b) => a + b), media.bytes);
      expect(server.sent.first, size * 1024 * 1024);
      expect(server.reservation!['tripId'], 'trip-a');
      expect(server.reservation!['stageId'], 'stage-b');
      expect(server.reservation!['sourceKind'], 'mobile');
      expect(source.existsSync(), isTrue);
    });
  }
  test('lost reserve response persists the same UUID across controllers', () async {
    final server = FakeMediaServer(root, source)..loseReserve = true;
    final first = server.controller();
    expect(await start(first), isTrue);
    final id = first.jobs.single.id;
    expect(first.jobs.single.state, 'failed');
    expect(first.jobs.single.assetId, isNull);
    first.dispose();
    final second = server.controller();
    addTearDown(second.dispose);
    await second.load();
    expect(second.jobs.single.id, id);
    await second.resume(id);
    expect(second.jobs.single.state, 'complete');
    expect(server.reserves, 2);
    expect(server.identity, id);
  });
  test('Wi-Fi only waits without reserving; cancel local draft retains original', () async {
    final server = FakeMediaServer(root, source)..wifi = false;
    final controller = server.controller();
    addTearDown(controller.dispose);
    expect(await start(controller), isTrue);
    expect(server.requests, 0);
    expect(controller.jobs.single.state, 'paused');
    await controller.discard(controller.jobs.single.id);
    expect(controller.jobs.single.state, 'cancelled');
    expect(server.requests, 0);
    expect(source.existsSync(), isTrue);
  });
  test('authoritative quota rejection never sends a block', () async {
    final server = FakeMediaServer(root, source)..quota = 1;
    final controller = server.controller();
    addTearDown(controller.dispose);
    expect(await start(controller), isTrue);
    expect(controller.jobs.single.state, 'failed');
    expect(server.reserves, 1);
    expect(server.identity, isNull);
    expect(controller.jobs.single.reserveAttempted, isFalse);
    expect(server.sent, isEmpty);
    expect(controller.message, contains('Ikke nok'));
  });
  test('membership denied before reservation, no chunks or completion', () async {
    final server = FakeMediaServer(root, source)..deny = true;
    final controller = server.controller();
    addTearDown(controller.dispose);
    await start(controller);
    expect(controller.jobs.single.state, 'failed');
    expect(server.sent, isEmpty);
    expect(server.finalizations, 0);
  });
  test('changed staged copy after ambiguous reserve cannot be sent', () async {
    final server = FakeMediaServer(root, source)..loseReserve = true;
    final controller = server.controller();
    addTearDown(controller.dispose);
    await start(controller);
    final file = Directory('${root.path}/govia-media-transfers').listSync(recursive: true).whereType<File>().singleWhere((f) => f.path.endsWith('.media')).openSync(mode: FileMode.append);
    file.writeByteSync(1);
    file.closeSync();
    await controller.resume(controller.jobs.single.id);
    expect(controller.jobs.single.state, 'paused');
    expect(server.reserves, 1);
    expect(server.sent, isEmpty);
  });
  test('same-size changed source is rejected by persisted SHA-256', () async {
    final server = FakeMediaServer(root, source)..loseReserve = true;
    final controller = server.controller();
    addTearDown(controller.dispose);
    await start(controller);
    final file = Directory('${root.path}/govia-media-transfers').listSync(recursive: true).whereType<File>().singleWhere((f) => f.path.endsWith('.media')).openSync(mode: FileMode.write);
    file.writeByteSync(1);
    file.truncateSync(media.bytes);
    file.closeSync();
    expect(source.lengthSync(), media.bytes);
    await controller.resume(controller.jobs.single.id);
    expect(controller.jobs.single.state, 'paused');
    expect(server.reserves, 1);
    expect(server.sent, isEmpty);
  });
  test('known pending reservation is discarded only after server confirmation', () async {
    final server = FakeMediaServer(root, source)..failChunk = true;
    final controller = server.controller();
    addTearDown(controller.dispose);
    await start(controller);
    expect(controller.jobs.single.assetId, asset);
    expect(controller.jobs.single.state, 'failed');
    await controller.discard(controller.jobs.single.id);
    expect(server.cancelled, isTrue);
    expect(controller.jobs.single.state, 'cancelled');
    expect(source.existsSync(), isTrue);
  });
  test('lost final status reconciles ready even after picker cache is removed', () async {
    final server = FakeMediaServer(root, source)..failStatusAfterFinalize = true;
    final controller = server.controller();
    addTearDown(controller.dispose);
    await start(controller);
    expect(controller.jobs.single.state, 'failed');
    expect(server.ready, isTrue);
    final total = source.lengthSync();
    // The server retains total even if a local picker cache is evicted.
    server.knownTotal = total;
    source.deleteSync();
    await controller.resume(controller.jobs.single.id);
    expect(controller.jobs.single.state, 'complete');
    expect(server.finalizations, 1);
    expect(server.reserves, 1);
  });
  test('journal is not visible to another account', () async {
    final server = FakeMediaServer(root, source)..wifi = false;
    final first = server.controller();
    await start(first);
    first.dispose();
    server.owner = 'user-b';
    final second = server.controller(account: 'user-b');
    addTearDown(second.dispose);
    await second.load();
    expect(second.jobs, isEmpty);
    expect(server.requests, 0);
  });
  test('account change while awaiting token prevents the request', () async {
    var current = true;
    final token = Completer<String?>();
    final api = SharedMediaApi(isCurrent: () => current, token: (_) => token.future,
      clientFactory: () => MockClient((_) async => throw StateError('Unexpected request')));
    final pending = api.discover();
    current = false;
    token.complete('other-account-token');
    await expectLater(pending, throwsA(isA<ApiException>().having((e) => e.code, 'code', 'session_changed')));
  });
  test('401 refresh is bounded and reuses the same request', () async {
    final refreshes = <bool>[];
    final tokens = <String?>[];
    final api = SharedMediaApi(isCurrent: () => true, token: (refresh) async { refreshes.add(refresh); return refresh ? 'new' : 'old'; },
      clientFactory: () => MockClient((request) async {
        tokens.add(request.headers['authorization']);
        if (tokens.length == 1) return http.Response('{}', 401);
        return http.Response(File('test/fixtures/media_backend_v086650.json').readAsStringSync(), 200);
      }));
    expect((await api.discover()).mobileWriteConfigured, isFalse);
    expect(refreshes, [false, true]);
    expect(tokens, ['Bearer old', 'Bearer new']);
  });
}
