import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/config/app_config.dart';
import 'shared_media_api.dart';

final _idPattern = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', caseSensitive: false);

String? _verifiedSha256(Object? value) {
  if (value is! String || !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(value)) {
    return null;
  }
  return value.toLowerCase();
}

/// Only exact, server-ready content fingerprints are considered duplicates.
/// Older server registries may omit sha256; size alone is never a match.
class TripMediaDuplicateIndex {
  final Map<int, Set<String>> _known = {};
  final Set<int> _unknownSizes = {};

  void add(int bytes, String digest) {
    final verified = _verifiedSha256(digest);
    if (bytes > 0 && verified != null) {
      (_known[bytes] ??= <String>{}).add(verified);
    }
  }

  void addUnknown(int bytes) => _unknownSizes.add(bytes);
  bool hasKnownSize(int bytes) => _known.containsKey(bytes);
  bool hasUnknownSize(int bytes) => _unknownSizes.contains(bytes);
  bool contains(int bytes, String digest) => _known[bytes]?.contains(digest.toLowerCase()) == true;
}

class GalleryAsset {
  GalleryAsset.fromJson(Map<String, dynamic> row)
      : id = row['id'] as String, owner = row['owner_id'] as String,
        name = row['original_name'] as String, mime = row['mime_type'] as String,
        video = row['media_type'] == 'video', bytes = row['size_bytes'] as int,
        sha256 = _verifiedSha256(row['sha256']),
        provider = row['storage_provider'] as String, bucket = row['storage_bucket'] as String,
        path = row['storage_path'] as String, tripId = row['tripId'] as String?,
        stageId = row['stageId'] as String?, date = DateTime.tryParse('${row['ready_at'] ?? row['created_at']}') {
    if (!_idPattern.hasMatch(id) || owner.isEmpty || bytes <= 0 || row['state'] != 'ready' ||
        !const {'image', 'video'}.contains(row['media_type']) ||
        !mime.startsWith(video ? 'video/' : 'image/') || path != 'assets/$id/original' ||
        !((provider == 'local' && bucket == 'govia-local') ||
          (provider == 'supabase' && bucket == 'govia-media-private'))) {
      throw const FormatException('Ugyldig medieregister.');
    }
  }
  final String id, owner, name, mime, provider, bucket, path;
  final String? tripId, stageId, sha256;
  final bool video;
  final int bytes;
  final DateTime? date;
}

class GalleryPage {
  GalleryPage.fromJson(Map<String, dynamic> data, {required int requestedOffset, int requestedLimit = 24})
      : assets = (data['assets'] as List).map((row) => GalleryAsset.fromJson(Map<String, dynamic>.from(row as Map))).toList(growable: false),
        total = data['total'] as int, photos = data['photos'] as int, videos = data['videos'] as int,
        offset = data['offset'] as int {
    if (offset != requestedOffset || total < 0 || photos < 0 || videos < 0 || assets.length > requestedLimit ||
        (assets.isEmpty && offset < total)) {
      throw const FormatException('Ugyldig medieside.');
    }
  }
  final List<GalleryAsset> assets;
  final int total, photos, videos, offset;
  int get nextOffset => offset + assets.length;
  bool get hasMore => nextOffset < total;
}

class GalleryContent {
  const GalleryContent(this.uri, this.headers);
  final Uri uri;
  final Map<String, String> headers;
}

/// Read-only registry queries use a separate transport from the upload queue.
/// All links and originals remain subject to the existing server/Storage RLS.
/// Both storage providers use the same authenticated range-capable download route.
class MediaGallery {
  MediaGallery({required this.owner, required this.api, required this.isCurrent});
  final String owner;
  final SharedMediaApi api;
  final bool Function() isCurrent;

  void check() {
    if (!isCurrent()) { throw StateError('Brukerøkten er endret.'); }
  }

  Future<GalleryPage> page({required bool own, String? trip, String? stage, String filter = 'all', int offset = 0, int limit = 24}) async {
    check();
    if (!own && (trip == null || trip.isEmpty)) { throw ArgumentError('Velg tur.'); }
    if (limit < 1 || limit > 24) { throw ArgumentError('Ugyldig sidestørrelse.'); }
    final route = own ? '/api/v1/media/library' : '/api/v1/media/trips/${Uri.encodeComponent(trip!)}/assets';
    final query = Uri(queryParameters: {
      if (own) 'scope': trip == null ? 'mine' : 'shared_by_me',
      if (own && trip != null) 'tripId': trip,
      'limit': '$limit', 'offset': '$offset', 'filter': filter, 'stage': stage ?? 'all', 'sort': 'newest',
    }).query;
    final result = GalleryPage.fromJson(await api.data('GET', '$route?$query'), requestedOffset: offset, requestedLimit: limit);
    check();
    if (result.assets.any((a) => (own && a.owner != owner) || (trip != null && a.tripId != trip) ||
        (stage != null && (stage == 'none' ? a.stageId != null : a.stageId != stage)))) {
      throw const FormatException('Ugyldig medietilknytning.');
    }
    return result;
  }

  /// Page the actual trip registry, including other clients and all stages.
  /// Previously verified local hashes are usable only when that exact ready
  /// asset is still in the registry. Do not use stale upload history alone.
  Future<TripMediaDuplicateIndex> duplicateIndex(String trip, {Map<String, ({int bytes, String digest})> local = const {}}) {
    var stopped = false;
    Future<TripMediaDuplicateIndex> scan() async {
      final result = TripMediaDuplicateIndex();
      final seen = <String>{};
      var offset = 0;
      while (true) {
        if (stopped) throw TimeoutException('Duplikatkontrollen er avsluttet.');
        final currentPage = await page(own: false, trip: trip, offset: offset);
        if (stopped) throw TimeoutException('Duplikatkontrollen er avsluttet.');
        for (final asset in currentPage.assets) {
          if (!seen.add(asset.id)) {
            throw const FormatException('Medieregisteret ble endret under kontrollen.');
          }
          final previous = asset.owner == owner ? local[asset.id] : null;
          final digest = asset.sha256 ?? (previous?.bytes == asset.bytes ? previous?.digest : null);
          if (digest == null) {
            result.addUnknown(asset.bytes);
          } else {
            result.add(asset.bytes, digest);
          }
        }
        if (!currentPage.hasMore) return result;
        offset = currentPage.nextOffset;
      }
    }
    return scan().timeout(const Duration(seconds: 20), onTimeout: () {
      stopped = true;
      api.abort();
      throw TimeoutException('Duplikatkontroll tok for lang tid.');
    });
  }

  static Uri trustedStorageUrl(String value) {
    final uri = Uri.parse(value);
    if (uri.scheme != 'https' || uri.origin != Uri.parse(AppConfig.supabaseUrl).origin ||
        uri.userInfo.isNotEmpty || uri.hasFragment || !uri.path.startsWith('/storage/v1/object/sign/govia-media-private/')) {
      throw const FormatException('Ugyldig lagringsadresse.');
    }
    return uri;
  }

  Future<Map<String, Uri>> thumbnails(List<GalleryAsset> assets) async {
    if (assets.isEmpty) { return {}; }
    check();
    final ids = assets.map((a) => a.id).toSet();
    final data = await api.data('POST', '/api/v1/media/thumbnails', json: {'ids': ids.toList()});
    check();
    final result = <String, Uri>{};
    for (final row in data['thumbnails'] as List) {
      if (row is Map && ids.contains(row['id']) && row['available'] == true && row['url'] is String) {
        try { result[row['id'] as String] = trustedStorageUrl(row['url'] as String); } on FormatException { /* no unsafe fallback */ }
      }
    }
    return result;
  }

  Future<GalleryContent> content(GalleryAsset asset) async {
    check();
    final token = await api.token(false);
    check();
    if (token == null || token.isEmpty) { throw StateError('Innlogging kreves.'); }
    final uri = Uri.parse(AppConfig.apiBaseUrl).resolve('/api/v1/media/assets/${asset.id}/local-download');
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) { throw StateError('Ugyldig serveradresse.'); }
    return GalleryContent(uri, {'Authorization': 'Bearer $token'});
  }

  Future<void> unshare(GalleryAsset asset) async {
    check();
    if (asset.owner != owner || asset.tripId == null) { throw StateError('Du kan bare fjerne egen deling.'); }
    final result = await api.data('DELETE', '/api/v1/media/assets/${asset.id}/trips/${Uri.encodeComponent(asset.tripId!)}');
    check();
    if (result['unlinked'] != true || result['originalDeleted'] != false) { throw StateError('Delingen ble ikke bekreftet fjernet.'); }
  }

  /// Explicit user download, streamed to a private temporary file. No full video
  /// buffer, no original deletion, no silent publication before size validation.
  Future<void> download(GalleryAsset asset, bool Function() viewCurrent) async {
    void ensureCurrent() { check(); if (!viewCurrent()) { throw StateError('Visningen er lukket.'); } }
    ensureCurrent();
    if (!Platform.isAndroid) { throw UnsupportedError('Nedlasting støttes på Android.'); }
    const channel = MethodChannel('no.govia.mobile/media_selection');
    final legacy = await channel.invokeMethod<bool>('needsLegacyStorage') ?? false;
    if (legacy && !(await Permission.storage.request()).isGranted) { throw StateError('Lagringstillatelse kreves.'); }
    ensureCurrent();
    final source = await content(asset);
    ensureCurrent();
    final extension = const {'image/jpeg':'jpg', 'image/png':'png', 'image/webp':'webp', 'image/heic':'heic', 'video/mp4':'mp4', 'video/quicktime':'mov', 'video/webm':'webm'}[asset.mime];
    if (extension == null) { throw StateError('Ukjent medieformat.'); }
    final temp = await (await getTemporaryDirectory()).createTemp('govia-gallery-');
    final client = http.Client();
    try {
      ensureCurrent();
      final request = http.Request('GET', source.uri)..followRedirects = false;
      request.headers.addAll(source.headers);
      final response = await client.send(request).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200 || (response.contentLength != null && response.contentLength != asset.bytes)) {
        throw StateError('Nedlastingen ble avvist.');
      }
      final file = File('${temp.path}/original.$extension');
      final sink = file.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
          ensureCurrent();
          received += chunk.length;
          if (received > asset.bytes) { throw StateError('Ugyldig filstørrelse.'); }
          sink.add(chunk);
          await sink.flush();
        }
      } finally { await sink.close(); }
      ensureCurrent();
      if (received != asset.bytes || await file.length() != asset.bytes) { throw StateError('Ufullstendig fil.'); }
      ensureCurrent();
      await channel.invokeMethod<void>('saveCapture', {'path': file.path, 'video': asset.video, 'name': asset.name});
      ensureCurrent();
    } finally {
      client.close();
      await temp.delete(recursive: true);
    }
  }
}
