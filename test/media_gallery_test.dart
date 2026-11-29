import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:govia_mobile/core/config/app_config.dart';
import 'package:govia_mobile/features/media/data/media_gallery.dart';
import 'package:govia_mobile/features/media/data/shared_media_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const id = '12345678-1234-4234-8234-123456789abc';
Map<String, dynamic> row({String owner = 'user-a', String? trip, String? stage, bool local = true}) => {
  'id': id, 'owner_id': owner, 'original_name': 'test.mp4', 'mime_type': 'video/mp4', 'media_type': 'video',
  'state': 'ready', 'size_bytes': 100, 'storage_provider': local ? 'local' : 'supabase',
  'storage_bucket': local ? 'govia-local' : 'govia-media-private', 'storage_path': 'assets/$id/original',
  'tripId': trip, 'stageId': stage, 'created_at': '2026-11-29T10:00:00Z',
};
Map<String, dynamic> page(Map<String, dynamic> asset, {int offset = 0, int total = 1}) => {
  'assets': [asset], 'offset': offset, 'limit': 24, 'total': total, 'photos': 0, 'videos': total,
};
http.Response ok(Map<String, dynamic> data) => http.Response(jsonEncode({'ok': true, 'data': data}), 200);
String signed(String path) => '${AppConfig.supabaseUrl}/storage/v1/object/sign/govia-media-private/$path?token=example';

MediaGallery gallery(Future<http.Response> Function(http.Request) handler, {bool Function()? current}) {
  bool active() => current?.call() ?? true;
  return MediaGallery(owner: 'user-a', isCurrent: active,
    api: SharedMediaApi(isCurrent: active, token: (_) async => 'user-token', clientFactory: () => MockClient(handler)));
}

void main() {
  test('personal list uses authenticated registry and server pagination', () async {
    final service = gallery((request) async {
      expect(request.url.path, '/api/v1/media/library');
      expect(request.url.queryParameters, containsPair('scope', 'mine'));
      expect(request.url.queryParameters, containsPair('offset', '24'));
      expect(request.headers['authorization'], 'Bearer user-token');
      return ok(page(row(), offset: 24, total: 50));
    });
    final result = await service.page(own: true, offset: 24);
    expect(result.assets.single.id, id);
    expect(result.nextOffset, 25);
    expect(result.hasMore, isTrue);
  });
  test('trip gallery returns other members and stage/type filter', () async {
    final service = gallery((request) async {
      expect(request.url.path, '/api/v1/media/trips/trip-a/assets');
      expect(request.url.queryParameters, containsPair('stage', 'stage-a'));
      expect(request.url.queryParameters, containsPair('filter', 'videos'));
      return ok(page(row(owner: 'user-b', trip: 'trip-a', stage: 'stage-a')));
    });
    expect((await service.page(own: false, trip: 'trip-a', stage: 'stage-a', filter: 'videos')).assets.single.owner, 'user-b');
  });
  test('own trip scope is shared_by_me', () async {
    final service = gallery((request) async {
      expect(request.url.queryParameters, containsPair('scope', 'shared_by_me'));
      expect(request.url.queryParameters, containsPair('tripId', 'trip-a'));
      return ok(page(row(trip: 'trip-a')));
    });
    expect((await service.page(own: true, trip: 'trip-a')).assets.single.tripId, 'trip-a');
  });
  test('rejects foreign owner and mismatched trip', () async {
    final service = gallery((_) async => ok(page(row(owner: 'user-b', trip: 'trip-b'))));
    await expectLater(service.page(own: true), throwsFormatException);
    await expectLater(service.page(own: false, trip: 'trip-a'), throwsFormatException);
  });
  test('rejects non-ready or arbitrary original path', () {
    expect(() => GalleryAsset.fromJson({...row(), 'state': 'pending'}), throwsFormatException);
    expect(() => GalleryAsset.fromJson({...row(), 'storage_path': 'private/other'}), throwsFormatException);
  });
  test('both storage providers use the same authenticated original route', () async {
    final service = gallery((_) async => throw StateError('Unexpected JSON request'));
    final local = await service.content(GalleryAsset.fromJson(row()));
    expect(local.uri.path, '/api/v1/media/assets/$id/local-download');
    expect(local.headers['Authorization'], 'Bearer user-token');
    final cloud = await service.content(GalleryAsset.fromJson(row(local: false)));
    expect(cloud.uri, local.uri);
    expect(cloud.headers, local.headers);
  });
  test('thumbnail batch rejects untrusted URL and unknown ids', () async {
    final service = gallery((request) async {
      expect(request.url.path, '/api/v1/media/thumbnails');
      expect(jsonDecode(request.body)['ids'], [id]);
      return ok({'thumbnails': [
        {'id': id, 'available': true, 'url': 'https://untrusted.example/object'},
        {'id': 'other', 'available': true, 'url': signed('assets/other/thumbnail.webp')},
      ]});
    });
    expect(await service.thumbnails([GalleryAsset.fromJson(row())]), isEmpty);
  });
  test('only owner can unlink own contribution, not delete original', () async {
    var calls = 0;
    final service = gallery((request) async {
      calls++;
      expect(request.method, 'DELETE');
      expect(request.url.path, '/api/v1/media/assets/$id/trips/trip-a');
      return ok({'unlinked': true, 'originalDeleted': false});
    });
    await expectLater(service.unshare(GalleryAsset.fromJson(row(owner: 'user-b', trip: 'trip-a'))), throwsStateError);
    expect(calls, 0);
    await service.unshare(GalleryAsset.fromJson(row(trip: 'trip-a')));
    expect(calls, 1);
  });
  test('account change discards late registry reply', () async {
    var active = true;
    final entered = Completer<void>();
    final pending = Completer<http.Response>();
    final service = gallery((_) { entered.complete(); return pending.future; }, current: () => active);
    final result = service.page(own: true);
    final expectation = expectLater(result, throwsA(anything));
    await entered.future;
    active = false;
    pending.complete(ok(page(row())));
    await expectation;
  });
  test('duplicate index pages the trip and uses exact known fingerprints, not filenames', () async {
    const otherId = '12345678-1234-4234-8234-123456789abd';
    const unknownId = '12345678-1234-4234-8234-123456789abe';
    final firstHash = List.filled(64, 'a').join();
    final otherHash = List.filled(64, 'b').join();
    final staleHash = List.filled(64, 'c').join();
    final offsets = <String>[];
    final service = gallery((request) async {
      expect(request.url.path, '/api/v1/media/trips/trip-a/assets');
      expect(request.url.queryParameters['stage'], 'all');
      final offset = request.url.queryParameters['offset']!;
      offsets.add(offset);
      return switch (offset) {
        '0' => ok(page(row(trip: 'trip-a'), total: 3)),
        '1' => ok(page({...row(owner: 'desktop-user', trip: 'trip-a'), 'id': otherId, 'storage_path': 'assets/$otherId/original', 'sha256': otherHash}, offset: 1, total: 3)),
        '2' => ok(page({...row(owner: 'desktop-user', trip: 'trip-a'), 'id': unknownId, 'storage_path': 'assets/$unknownId/original', 'sha256': 'unverified'}, offset: 2, total: 3)),
        _ => throw StateError('Unexpected offset'),
      };
    });
    final result = await service.duplicateIndex('trip-a', local: {
      id: (bytes: 100, digest: firstHash),
      'not-in-registry': (bytes: 100, digest: staleHash),
      unknownId: (bytes: 100, digest: staleHash),
    });
    expect(offsets, ['0', '1', '2']);
    expect(result.contains(100, firstHash), isTrue);
    expect(result.contains(100, otherHash), isTrue);
    expect(result.contains(101, firstHash), isFalse);
    expect(result.contains(100, staleHash), isFalse);
    expect(result.hasUnknownSize(100), isTrue);
  });

  test('removed asset cannot be treated as duplicate based only on local history', () async {
    final service = gallery((_) async => ok({'assets': [], 'total': 0, 'photos': 0, 'videos': 0, 'offset': 0}));
    final hash = List.filled(64, 'a').join();
    final result = await service.duplicateIndex('trip-a', local: {id: (bytes: 100, digest: hash)});
    expect(result.contains(100, hash), isFalse);
    expect(result.hasKnownSize(100), isFalse);
  });

}
