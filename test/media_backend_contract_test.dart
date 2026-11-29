import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:govia_mobile/core/network/api_client.dart';
import 'package:govia_mobile/core/network/media_backend_contract.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final fixture = File('test/fixtures/media_backend_v086650.json').readAsStringSync();
  Map<String, dynamic> envelope() => jsonDecode(fixture) as Map<String, dynamic>;
  test('reads actual v0.86.650 contract without enabling private upload', () {
    final contract = MediaBackendContract.fromEnvelope(envelope());
    expect(contract.mimeTypes, contains('video/mp4'));
    expect(contract.mobileWriteConfigured, isFalse);
  });
  test('rejects unsupported protocol and untrusted routes', () {
    final wrongVersion = envelope();
    (wrongVersion['data'] as Map)['version'] = 2;
    expect(() => MediaBackendContract.fromEnvelope(wrongVersion), throwsA(isA<ApiException>()));
    final wrongRoute = envelope();
    ((wrongRoute['data'] as Map)['shared'] as Map)['routes'] = {'reserve': 'https://example.invalid'};
    expect(() => MediaBackendContract.fromEnvelope(wrongRoute), throwsA(isA<ApiException>()));
  });
  test('rejects private server upload and non-resumable protocol', () {
    final wrong = envelope();
    ((wrong['data'] as Map)['privateCloud'] as Map)['serverUpload'] = true;
    expect(() => MediaBackendContract.fromEnvelope(wrong), throwsA(isA<ApiException>()));
    final noResume = envelope();
    ((noResume['data'] as Map)['shared'] as Map)['resumable'] = false;
    expect(() => MediaBackendContract.fromEnvelope(noResume), throwsA(isA<ApiException>()));
  });
  test('discovery uses authenticated mobile GET, not an upload', () async {
    final api = ApiClient(accessTokenProvider: () async => 'test-token', client: MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, MediaBackendContract.discoveryPath);
      expect(request.headers['authorization'], 'Bearer test-token');
      expect(request.headers['x-govia-client'], 'mobile');
      return http.Response(fixture, 200);
    }));
    expect((await MediaBackendContract.discover(api, () => 'user-a')).mobileWriteConfigured, isFalse);
  });
  test('signed out never requests discovery', () async {
    final api = ApiClient(client: MockClient((_) async => throw StateError('Unexpected request')));
    await expectLater(MediaBackendContract.discover(api, () => null), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'missing_session')));
  });
  test('delayed discovery cannot be accepted after user change', () async {
    final response = Completer<http.Response>();
    final started = Completer<void>();
    String? owner = 'user-a';
    final api = ApiClient(client: MockClient((_) {
      started.complete();
      return response.future;
    }));
    final pending = MediaBackendContract.discover(api, () => owner);
    await started.future;
    owner = 'user-b';
    response.complete(http.Response(fixture, 200));
    await expectLater(pending, throwsA(isA<ApiException>().having((e) => e.code, 'code', 'session_changed')));
  });
  test('server denial remains an error rather than an enabled contract', () async {
    final api = ApiClient(client: MockClient((_) async => http.Response('{"ok":false,"error":{"code":"media_account_inactive","message":"Denied"}}', 403)));
    await expectLater(MediaBackendContract.discover(api, () => 'user-a'), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 403)));
  });
}
