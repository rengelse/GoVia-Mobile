import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;

import '../../../core/network/api_client.dart';
import '../../../core/network/media_backend_contract.dart';
import 'media_selection.dart';
import 'shared_media_api.dart';

final _uuidPattern = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$', caseSensitive: false);
String _uuid() {
  final random = Random.secure();
  final b = List<int>.generate(16, (_) => random.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final s = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

String? sharedMediaMime(String name) => const <String, String>{
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp',
  'heic': 'image/heic', 'mp4': 'video/mp4', 'mov': 'video/quicktime', 'webm': 'video/webm',
}[name.split('.').last.toLowerCase()];

class SharedTransfer {
  SharedTransfer({required this.id, required this.path, required this.name, required this.bytes,
    required this.mime, required this.tripId, required this.tripName, this.stageId, required this.wifiOnly});
  final String id, path, name, mime, tripId, tripName;
  final String? stageId;
  final int bytes;
  final bool wifiOnly;
  String? assetId, digest;
  bool reserveAttempted = false;
  int offset = 0;
  String state = 'queued';
  String? notice;
  bool get terminal => state == 'complete' || state == 'cancelled';
  Map<String, dynamic> get draft => {'filename': name, 'mimeType': mime, 'sourceKind': 'mobile',
    'tripId': tripId, 'stageId': stageId, 'expectedBytes': bytes, 'resumable': true, 'requestId': id};
  Map<String, dynamic> toJson() => {'id': id, 'path': path, 'name': name, 'bytes': bytes, 'mime': mime,
    'tripId': tripId, 'tripName': tripName, 'stageId': stageId, 'wifiOnly': wifiOnly,
    'assetId': assetId, 'digest': digest, 'reserveAttempted': reserveAttempted,
    'offset': offset, 'state': state, 'notice': notice};
  factory SharedTransfer.fromJson(Map<String, dynamic> j) {
    final job = SharedTransfer(id: j['id'] as String, path: j['path'] as String, name: j['name'] as String,
      bytes: j['bytes'] as int, mime: j['mime'] as String, tripId: j['tripId'] as String,
      tripName: j['tripName'] as String, stageId: j['stageId'] as String?, wifiOnly: j['wifiOnly'] as bool);
    job.assetId = j['assetId'] as String?;
    job.digest = j['digest'] as String?;
    job.reserveAttempted = j['reserveAttempted'] as bool;
    job.offset = j['offset'] as int;
    job.state = j['state'] as String;
    job.notice = j['notice'] as String?;
    if (!_uuidPattern.hasMatch(job.id) || (job.assetId != null && !_uuidPattern.hasMatch(job.assetId!)) ||
        job.bytes <= 0 || job.offset < 0 || job.offset > job.bytes || job.tripId.isEmpty ||
        (job.digest != null && !RegExp(r'^[a-f0-9]{64}$').hasMatch(job.digest!)) ||
        (job.reserveAttempted && job.digest == null) ||
        (job.assetId != null && !job.reserveAttempted) ||
        !const {'queued', 'paused', 'failed', 'complete', 'cancelled', 'sending', 'verifying', 'preparing'}.contains(job.state)) {
      throw const FormatException('Ugyldig overføringsjournal.');
    }
    if (!job.terminal && job.state != 'queued') job.state = 'paused';
    return job;
  }
}

/// Foreground-only transfer controller. Journal is app-private, account-bound,
/// and written before a reserve request or the first chunk. Never deletes originals.
/// OS background workers and durable source staging are a later release.
class SharedMediaTransfers extends ChangeNotifier {
  SharedMediaTransfers({required this.owner, required this.api, required this.isCurrent,
    required this.networkAllowed, Future<Directory> Function()? directory,
    Future<void> Function(Duration)? delay}) : _directory = directory ?? getApplicationSupportDirectory,
      _delay = delay ?? ((duration) => Future<void>.delayed(duration));
  final String owner;
  final SharedMediaApi api;
  final bool Function() isCurrent;
  final Future<bool> Function(bool wifiOnly) networkAllowed;
  final Future<Directory> Function() _directory;
  final Future<void> Function(Duration) _delay;
  static bool _operationActive = false;
  final List<SharedTransfer> _jobs = [];
  List<SharedTransfer> get jobs => List.unmodifiable(_jobs);
  bool busy = false, loaded = false, _paused = false, _disposed = false;
  bool _foreground = true;
  String? message;
  int? availableBytes;
  bool quotaKnown = false;
  File? _journal;
  SharedTransfer? active;

  bool get _current => !_disposed && isCurrent();
  void _emit() { if (_current) notifyListeners(); }
  void _check() {
    if (!_current) throw ApiException('Brukerøkten er endret.', code: 'session_changed');
    if (_paused || !_foreground) throw const _TransferPaused('Overføringen er satt på pause.');
  }
  Future<void> _network(bool wifiOnly) async {
    _check();
    final allowed = await networkAllowed(wifiOnly);
    _check();
    if (!allowed) throw _TransferPaused(wifiOnly ? 'Venter på Wi-Fi. Fortsett når nettverket er tilgjengelig.' : 'Ingen nettforbindelse.');
  }
  void setForeground(bool foreground) {
    _foreground = foreground;
    if (!foreground && busy) pause();
  }
  void pause() {
    _paused = true;
    api.abort();
  }

  Future<void> _read() async {
    if (!_current) throw StateError('Økten er endret.');
    final root = await _directory();
    final key = sha256.convert(utf8.encode(owner)).toString();
    final dir = Directory('${root.path}/govia-media-transfers');
    await dir.create(recursive: true);
    final journal = File('${dir.path}/$key.json');
    final existing = <SharedTransfer>[];
    if (await journal.exists()) {
      final obj = jsonDecode(await journal.readAsString()) as Map<String, dynamic>;
      if (obj['owner'] != owner || obj['version'] != 1) throw const FormatException('Ugyldig journal.');
      for (final row in obj['jobs'] as List) {
        existing.add(SharedTransfer.fromJson(Map<String, dynamic>.from(row as Map)));
      }
      if (existing.map((j) => j.id).toSet().length != existing.length) throw const FormatException('Duplisert overførings-ID.');
    }
    if (!_current) throw StateError('Økten er endret.');
    _journal = journal;
    _jobs..clear()..addAll(existing);
    loaded = true;
  }
  Future<void> _save() async {
    // Save only the original owner's journal, including acknowledgement received
    // immediately before logout. No auth token or provider credentials stored.
    final target = _journal!;
    final temp = File('${target.path}.tmp');
    await temp.writeAsString(jsonEncode({'version': 1, 'owner': owner, 'jobs': _jobs.map((j) => j.toJson()).toList()}), flush: true);
    await temp.rename(target.path);
  }
  Future<void> load() async {
    if (!_current || busy) return;
    if (_operationActive) { message = 'En annen overføring avsluttes. Prøv igjen.'; _emit(); return; }
    _operationActive = true;
    busy = true;
    _emit();
    try { await _read(); message = null; }
    catch (_) { loaded = false; message = 'Kunne ikke lese overføringsjournalen. Ingen opplasting er startet.'; }
    finally { busy = false; _operationActive = false; _emit(); }
  }

  Future<void> _run(Future<void> Function() body) async {
    if (!_current || busy) return;
    if (_operationActive) { message = 'En annen overføring avsluttes. Prøv igjen.'; _emit(); return; }
    _operationActive = true;
    busy = true; _paused = false; message = null;
    _emit();
    try { await _read(); _check(); await body(); }
    catch (error) { message = _explain(error); }
    finally { active = null; busy = false; _operationActive = false; _emit(); }
  }

  Future<void> refreshQuota(bool wifiOnly) => _run(() async {
    await _network(wifiOnly);
    await _quota(wifiOnly);
  });

  Future<void> _quota(bool wifiOnly) async {
    final data = await _call(wifiOnly, 'GET', MediaBackendContract.routes['quota']!);
    final value = data['availableBytes'];
    if (!data.containsKey('availableBytes') || (value != null && (value is! int || value < 0))) {
      throw ApiException('Ugyldig kvotesvar.');
    }
    availableBytes = value as int?;
    quotaKnown = true;
    _emit();
  }

  /// Returns true only after the batch identity has been persisted. A later
  /// failed or paused job stays in the journal rather than becoming a new upload.
  Future<bool> start(List<SelectedMedia> files, {required String tripId, required String tripName,
      String? stageId, required bool wifiOnly}) async {
    var accepted = false;
    await _run(() async {
      if (tripId.trim().isEmpty || files.isEmpty) throw StateError('Velg tur og medier.');
      final batch = <SharedTransfer>[];
      for (final file in files) {
        final mime = sharedMediaMime(file.name);
        if (mime == null || file.bytes <= 0 || file.name.trim().isEmpty || file.name.length > 255 ||
            RegExp(r'[\x00-\x1f\x7f]').hasMatch(file.name)) {
          throw const _TransferPaused('En valgt fil har et format eller navn som ikke støttes av GoVia.');
        }
        if (_jobs.any((job) => !job.terminal && job.path == file.path && job.tripId == tripId && job.stageId == stageId)) {
          throw const _TransferPaused('En valgt fil har allerede en ventende overføring. Fortsett den fra Overføringer.');
        }
        batch.add(SharedTransfer(id: _uuid(), path: file.path, name: file.name, bytes: file.bytes,
          mime: mime, tripId: tripId, tripName: tripName, stageId: stageId, wifiOnly: wifiOnly));
      }
      _jobs.addAll(batch);
      try { await _save(); } catch (_) { _jobs.removeWhere(batch.contains); rethrow; }
      accepted = true;
      _emit();
      for (final job in batch) {
        if (!await _execute(job)) break;
      }
      if (batch.every((job) => job.state == 'complete')) {
        message = batch.length == 1 ? 'Mediet er delt med turen.' : '${batch.length} medier er delt med turen.';
      }
    });
    return accepted;
  }

  Future<void> resume(String id) => _run(() async {
    final job = _jobs.firstWhere((j) => j.id == id);
    if (!job.terminal) await _execute(job);
  });

  Future<void> discard(String id) => _run(() async {
    final job = _jobs.firstWhere((j) => j.id == id);
    if (job.terminal) return;
    active = job;
    if (job.assetId == null && job.reserveAttempted) {
      throw const _TransferPaused('Reservasjonens status er ukjent. Fortsett for å finne samme reservasjon først.');
    }
    if (job.assetId != null) {
      final status = await _status(job);
      if (status['ready'] == true) { await _complete(job); return; }
      final data = await _call(job.wifiOnly, 'DELETE', _route(job, 'discard'));
      if (data['discarded'] != true) throw ApiException('Serveren har ikke bekreftet opprydding.');
    }
    job.state = 'cancelled'; job.notice = null;
    quotaKnown = false;
    await _save(); _emit();
  });

  String _route(SharedTransfer job, String key, [int? offset]) => MediaBackendContract.routes[key]!
      .replaceAll('{assetId}', job.assetId!).replaceAll('{offset}', '${offset ?? 0}');

  Future<Map<String, dynamic>> _call(bool wifiOnly, String method, String path,
      {Object? json, Uint8List? bytes}) async {
    await _network(wifiOnly);
    _check();
    final data = await api.data(method, path, json: json, bytes: bytes);
    // The API checks the owner after each request; preserve confirmed results
    // even if pause was pressed while the server was completing a request.
    return data;
  }

  Future<Map<String, dynamic>> _status(SharedTransfer job) async {
    final data = await _call(job.wifiOnly, 'GET', _route(job, 'status'));
    final offset = data['offset'];
    final total = data['total'];
    final chunk = data['chunkBytes'];
    if (total is! int || total != job.bytes || offset is! int || offset < 0 || offset > total ||
        (data['ready'] == true && offset != total) ||
        (data['ready'] != true && (chunk is! int || chunk <= 0 || chunk > 16 * 1024 * 1024))) {
      throw ApiException('Ugyldig overføringsstatus.');
    }
    job.offset = offset;
    _emit();
    return data;
  }

  Future<void> _complete(SharedTransfer job) async {
    job.offset = job.bytes; job.state = 'complete'; job.notice = null;
    try { await _save(); } catch (_) { job.state = 'paused'; rethrow; }
    quotaKnown = false;
    _emit();
  }

  Future<bool> _execute(SharedTransfer job) async {
    active = job;
    job.notice = null;
    try {
      await _network(job.wifiOnly);
      _check();
      final contract = await api.discover();
      _check();
      if (!contract.mimeTypes.contains(job.mime)) throw ApiException('Filformatet støttes ikke.');
      if (job.assetId != null) {
        final existing = await _status(job);
        if (existing['ready'] == true) { await _complete(job); return true; }
        // All bytes are already on the server; the persisted hash is enough
        // to verify/finalize even if the picker cache has been evicted.
        if (job.offset == job.bytes && job.digest != null) {
          await _finish(job);
          return true;
        }
      }
      job.state = 'preparing'; _emit();
      final file = File(job.path);
      if (await file.length() != job.bytes) throw const _TransferPaused('Kildefilen er endret. Ikke opprett ny reservasjon.');
      // Bind the complete original to this request, without buffering the file.
      final digest = await sha256.bind(file.openRead().map((bytes) { _check(); return bytes; })).first;
      _check();
      if (job.digest != null && job.digest != digest.toString()) throw const _TransferPaused('Kildefilen er endret. Kan ikke fortsette samme overføring.');
      job.digest = digest.toString();
      await _save();
      if (job.assetId == null) {
        if (!job.reserveAttempted) {
          await _quota(job.wifiOnly);
          // Informational: the server may reclaim expired reservations in
          // reserve(). Never substitute a stale quota snapshot for that decision.
        }
        await _network(job.wifiOnly);
        final earlierAttempt = job.reserveAttempted;
        job.reserveAttempted = true;
        quotaKnown = false;
        await _save(); // durable before POST, even when response is lost
        Map<String, dynamic> reservation;
        try {
          reservation = await _call(job.wifiOnly, 'POST', MediaBackendContract.routes['reserve']!, json: job.draft);
        } on ApiException catch (error) {
          // Only a definitive rejection of the first attempt can clear the
          // ambiguity flag; never forget an earlier possibly accepted request.
          if (!earlierAttempt && (const {400, 401, 403, 413}.contains(error.statusCode) || error.code == 'media_quota_exceeded')) {
            job.reserveAttempted = false;
            await _save();
          }
          rethrow;
        }
        final id = reservation['assetId'];
        if (id is! String || !_uuidPattern.hasMatch(id) || !const {'server', 'tus'}.contains(reservation['uploadMode'])) {
          throw ApiException('Ugyldig reservasjonsrespons.');
        }
        job.assetId = id;
        await _save(); // before ANY chunk
      }
      var status = await _status(job);
      if (status['ready'] == true) { await _complete(job); return true; }
      job.state = 'sending'; _emit();
      final handle = await file.open();
      try {
        var noProgress = 0;
        while (job.offset < job.bytes) {
          await _network(job.wifiOnly);
          final before = job.offset;
          final count = min(status['chunkBytes'] as int, job.bytes - before);
          await handle.setPosition(before);
          final bytes = await handle.read(count);
          if (bytes.length != count) throw const _TransferPaused('Kildefilen ble endret under overføring.');
          try {
            final ack = await _call(job.wifiOnly, 'PUT', _route(job, 'chunk', before), bytes: bytes);
            if (ack['total'] != job.bytes || ack['offset'] != before + count) throw ApiException('Ugyldig blokkbekreftelse.', code: 'transfer_ack_unknown');
            job.offset = before + count;
          } catch (error) {
            if (!_recoverable(error)) rethrow;
            _check();
            await _delay(const Duration(seconds: 2));
            status = await _status(job); // never assume bytes were accepted
            if (status['ready'] == true) { await _complete(job); return true; }
            if (job.offset < before || job.offset > before + count) throw ApiException('Uventet serverposisjon.');
            if (job.offset == before && ++noProgress >= 3) rethrow;
          }
          if (job.offset > before) noProgress = 0;
          await _save(); _emit();
        }
      } finally { await handle.close(); }
      await _finish(job);
      return true;
    } catch (error) {
      job.state = _paused || !_current || error is _TransferPaused ? 'paused' : 'failed';
      job.notice = _paused ? 'Overføringen er satt på pause.' : _explain(error);
      message = job.notice;
      try { await _save(); } catch (_) { message = 'Kunne ikke lagre journalen. Kontroller serverstatus før ny overføring.'; loaded = false; }
      _emit();
      return false;
    }
  }

  Future<void> _finish(SharedTransfer job) async {
    job.state = 'verifying'; await _save(); _emit();
    // Do not finalize a second time while Supabase is verifying.
    var status = await _status(job);
    if (status['ready'] == true) { await _complete(job); return; }
    if (job.offset != job.bytes || job.digest == null) throw ApiException('Overføringen er ikke komplett.');
    if (status['verifying'] != true) {
      try { await _call(job.wifiOnly, 'POST', _route(job, 'finalize'), json: {'sha256': job.digest}); }
      catch (error) { if (!_recoverable(error)) rethrow; }
    }
    for (var i = 0; i < 60; i++) {
      status = await _status(job);
      if (status['ready'] == true) { await _complete(job); return; }
      if (status['verifying'] != true) throw const _TransferPaused('Ferdigstilling er ikke bekreftet. Fortsett for å kontrollere status.');
      await _delay(const Duration(seconds: 2));
    }
    throw const _TransferPaused('Serveren verifiserer fortsatt. Fortsett for å kontrollere status.');
  }

  bool _recoverable(Object e) => e is TimeoutException || e is SocketException || e is http.ClientException ||
      (e is ApiException && (e.code == 'transfer_offset_mismatch' || e.code == 'transfer_ack_unknown' ||
        e.code == 'transfer_not_started' || e.statusCode == 502 || e.statusCode == 503 || e.statusCode == 504));

  String _explain(Object error) {
    if (error is _TransferPaused) return error.message;
    if (error is FileSystemException) return 'Kildefilen eller overføringsjournalen er ikke tilgjengelig.';
    if (error is ApiException) {
      if (error.code == 'media_quota_exceeded') return 'Ikke nok ledig GoVia-lagring.';
      if (error.statusCode == 401 || error.statusCode == 403) return 'Innlogging eller tilgang til turen må kontrolleres.';
      if (error.statusCode == 404 || error.statusCode == 410) return 'Serveren finner ikke overføringen, eller reservasjonen er utløpt. Kontroller status før ny opplasting.';
      if (error.statusCode == 429) return 'Serveren ber om ventetid. Prøv igjen senere.';
      if (error.statusCode == 413) return 'Lagringsleverandøren avviser filstørrelsen.';
      return error.code == null ? error.message : '${error.message} (${error.code})';
    }
    return 'Overføringen kunne ikke fullføres. Kontroller nettverk og lokal lagring.';
  }

  @override
  void dispose() { _disposed = true; pause(); super.dispose(); }
}

class _TransferPaused implements Exception {
  const _TransferPaused(this.message);
  final String message;
}
