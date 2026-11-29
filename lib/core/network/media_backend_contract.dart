import 'api_client.dart';

/// Protocol discovery only; no storage reservation or upload is performed.
class MediaBackendContract {
  const MediaBackendContract._(this.mimeTypes, this.mobileWriteConfigured);

  final List<String> mimeTypes;
  final bool mobileWriteConfigured;
  static const discoveryPath = '/api/v1/media/transfer-capabilities';
  static const routes = <String, String>{
    'quota': '/api/v1/media/storage/quota',
    'reserve': '/api/v1/media/assets',
    'status': '/api/v1/media/assets/{assetId}/local-transfer',
    'chunk': '/api/v1/media/assets/{assetId}/local-chunk/{offset}',
    'finalize': '/api/v1/media/assets/{assetId}/finalize',
    'discard': '/api/v1/media/assets/{assetId}/local-transfer',
  };

  factory MediaBackendContract.fromEnvelope(Map<String, dynamic> envelope) {
    final data = envelope['data'];
    if (envelope['ok'] != true || data is! Map || data['version'] != 1) {
      throw ApiException('Medieprotokollen støttes ikke.', code: 'unsupported_media_contract');
    }
    final shared = data['shared'];
    final privateCloud = data['privateCloud'];
    if (shared is! Map || privateCloud is! Map ||
        shared['supported'] != true || shared['tripRequired'] != true ||
        shared['stageOptional'] != true || shared['resumable'] != true ||
        shared['requestIdRequired'] != true || shared['sourceKind'] != 'mobile' ||
        shared['checksum'] != 'sha256' || shared['chunkSizeFromStatus'] != true ||
        privateCloud['serverUpload'] != false || privateCloud['mobileWriteConfigured'] is! bool) {
      throw ApiException('Uforenlig mediekontrakt.', code: 'unsupported_media_contract');
    }
    final advertisedRoutes = shared['routes'];
    final mimeTypes = shared['mimeTypes'];
    if (advertisedRoutes is! Map ||
        routes.entries.any((entry) => advertisedRoutes[entry.key] != entry.value) ||
        mimeTypes is! List || mimeTypes.isEmpty || mimeTypes.any((value) => value is! String || value.isEmpty)) {
      throw ApiException('Ugyldig mediekontrakt.', code: 'unsupported_media_contract');
    }
    return MediaBackendContract._(List<String>.unmodifiable(mimeTypes.cast<String>()), privateCloud['mobileWriteConfigured'] as bool);
  }

  /// Call explicitly before future upload workflows; never during map startup.
  static Future<MediaBackendContract> discover(ApiClient api, String? Function() currentUserId) async {
    final owner = currentUserId();
    if (owner == null || owner.isEmpty) {
      throw ApiException('Innlogging kreves.', code: 'missing_session');
    }
    final response = await api.getJson(discoveryPath);
    if (currentUserId() != owner) {
      throw ApiException('Brukerkontoen er endret.', code: 'session_changed');
    }
    return MediaBackendContract.fromEnvelope(response);
  }
}
