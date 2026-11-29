import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/media_backend_contract.dart';

/// Dedicated, account-bound media transport. No redirect to a storage URL,
/// provider credentials, or changes to the navigation API client.
class SharedMediaApi {
  SharedMediaApi({required this.token, required this.isCurrent,
    http.Client Function()? clientFactory, String baseUrl = AppConfig.apiBaseUrl})
      : _factory = clientFactory ?? http.Client.new, _base = Uri.parse(baseUrl) {
    if (_base.scheme != 'https' || _base.host.isEmpty || _base.userInfo.isNotEmpty ||
        _base.hasQuery || _base.hasFragment || (_base.path.isNotEmpty && _base.path != '/')) {
      throw ArgumentError('Medie-API krever HTTPS.');
    }
  }
  final Future<String?> Function(bool refresh) token;
  final bool Function() isCurrent;
  final http.Client Function() _factory;
  final Uri _base;
  http.Client? _active;
  int _abortGeneration = 0;

  void abort() { _abortGeneration++; _active?.close(); }

  void _check() {
    if (!isCurrent()) throw ApiException('Brukerøkten er endret.', code: 'session_changed');
  }

  Future<Map<String, dynamic>> request(String method, String path, {Object? json, Uint8List? bytes}) async {
    final generation = _abortGeneration;
    for (var attempt = 0; attempt < 2; attempt++) {
      _check();
      final access = await token(attempt == 1);
      _check();
      if (generation != _abortGeneration) throw http.ClientException('Overføringen er stoppet.');
      if (access == null || access.isEmpty) throw ApiException('Innlogging kreves.', statusCode: 401);
      final uri = _base.resolve(path);
      if (uri.origin != _base.origin || !uri.path.startsWith('/api/v1/media/')) {
        throw ApiException('Ugyldig medieendepunkt.');
      }
      final req = http.Request(method, uri)..followRedirects = false;
      req.headers.addAll({'authorization': 'Bearer $access', 'accept': 'application/json',
        'x-govia-client': 'mobile', 'content-type': bytes == null ? 'application/json' : 'application/octet-stream'});
      if (bytes != null) {
        req.bodyBytes = bytes; // Request supplies exact Content-Length.
      } else if (json != null) {
        req.body = jsonEncode(json);
      }
      final client = _factory();
      _active = client;
      http.Response response;
      try {
        response = await client.send(req).then(http.Response.fromStream).timeout(const Duration(minutes: 3));
      } finally {
        client.close();
        if (identical(_active, client)) _active = null;
      }
      _check();
      if (response.statusCode == 401 && attempt == 0 && generation == _abortGeneration) continue;
      Object? decoded;
      try { decoded = jsonDecode(response.body); } on FormatException { decoded = null; }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final error = decoded is Map ? decoded['error'] : null;
        throw ApiException('Medie-API: HTTP ${response.statusCode}', statusCode: response.statusCode,
          code: error is Map ? error['code']?.toString() : null);
      }
      if (decoded is! Map<String, dynamic> || decoded['ok'] != true || decoded['data'] is! Map) {
        throw ApiException('Ugyldig svar fra medie-API.', code: 'invalid_media_response');
      }
      return decoded;
    }
    throw ApiException('Innlogging kreves.', statusCode: 401);
  }

  Future<MediaBackendContract> discover() async => MediaBackendContract.fromEnvelope(
    await request('GET', MediaBackendContract.discoveryPath));

  Future<Map<String, dynamic>> data(String method, String path, {Object? json, Uint8List? bytes}) async =>
      Map<String, dynamic>.from((await request(method, path, json: json, bytes: bytes))['data'] as Map);
}
