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
import 'media_gallery.dart';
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
    required this.mime, required this.tripId, required this.tripName, this.stageId, required this.wifiOnly, String? batchId}) : batchId = batchId ?? id;
  final String id, path, name, mime, tripId, tripName, batchId;
  final String? stageId;
  final int bytes;
  final bool wifiOnly;
  String? assetId, digest;
  bool reserveAttempted = false;
  bool staged = false;
  bool autoContinue = false;
  bool cancelRequested = false;
  int offset = 0;
  String state = 'queued';
  String? notice;
  bool get terminal => state == 'complete' || state == 'cancelled' || state == 'duplicate';
  Map<String, dynamic> get draft => {'filename': name, 'mimeType': mime, 'sourceKind': 'mobile',
    'tripId': tripId, 'stageId': stageId, 'expectedBytes': bytes, 'resumable': true, 'requestId': id};
  Map<String, dynamic> toJson() => {'id': id, 'path': path, 'name': name, 'bytes': bytes, 'mime': mime,
    'tripId': tripId, 'tripName': tripName, 'stageId': stageId, 'wifiOnly': wifiOnly,
    'assetId': assetId, 'digest': digest, 'reserveAttempted': reserveAttempted,
    'offset': offset, 'state': state, 'notice': notice, 'batchId': batchId, 'staged': staged, 'autoContinue': autoContinue, 'cancelRequested': cancelRequested};
  factory SharedTransfer.fromJson(Map<String, dynamic> j) {
    final job = SharedTransfer(id: j['id'] as String, path: j['path'] as String, name: j['name'] as String,
      bytes: j['bytes'] as int, mime: j['mime'] as String, tripId: j['tripId'] as String,
      tripName: j['tripName'] as String, stageId: j['stageId'] as String?, wifiOnly: j['wifiOnly'] as bool, batchId: j['batchId'] as String?);
    job.assetId = j['assetId'] as String?;
    job.digest = j['digest'] as String?;
    job.reserveAttempted = j['reserveAttempted'] as bool;
    job.staged = j['staged'] as bool? ?? false;
    job.autoContinue = j['autoContinue'] as bool? ?? false;
    job.cancelRequested = j['cancelRequested'] as bool? ?? false;
    job.offset = j['offset'] as int;
    job.state = j['state'] as String;
    job.notice = j['notice'] as String?;
    if (!_uuidPattern.hasMatch(job.id) || !_uuidPattern.hasMatch(job.batchId) || (job.assetId != null && !_uuidPattern.hasMatch(job.assetId!)) ||
        job.bytes <= 0 || job.offset < 0 || job.offset > job.bytes || job.tripId.isEmpty ||
        (job.digest != null && !RegExp(r'^[a-f0-9]{64}$').hasMatch(job.digest!)) ||
        (job.reserveAttempted && job.digest == null) ||
        (job.assetId != null && !job.reserveAttempted) ||
        !const {'queued', 'paused', 'failed', 'complete', 'cancelled', 'duplicate', 'sending', 'verifying', 'preparing'}.contains(job.state)) {
      throw const FormatException('Ugyldig overføringsjournal.');
    }
    if (const {'sending', 'verifying', 'preparing'}.contains(job.state)) job.state = 'paused';
    return job;
  }
}

/// Counts only batches in the current queue view, not lifetime upload history.
class SharedQueueSummary {
  SharedQueueSummary(Iterable<SharedTransfer> jobs) {
    for (final job in jobs) {
      total++;
      totalBytes += job.bytes;
      if (job.state != 'cancelled' && job.state != 'duplicate' && !job.cancelRequested) confirmedBytes += job.offset;
      if (job.cancelRequested) {
        cancelling++;
        continue;
      }
      switch (job.state) {
        case 'complete': completed++;
        case 'cancelled': cancelled++;
        case 'duplicate': duplicates++;
        case 'failed': failed++;
        case 'paused': paused++;
        case 'sending' || 'preparing' || 'verifying': running++;
        default: waiting++;
      }
    }
  }
  int total = 0, totalBytes = 0, confirmedBytes = 0, completed = 0,
      cancelled = 0, duplicates = 0, cancelling = 0, failed = 0, paused = 0, running = 0, waiting = 0;
  double get fraction => totalBytes == 0 ? 0.0 : confirmedBytes / totalBytes;
}

enum _QueueOutcome { completed, skipped, blocked, cancelRequested }

/// Account-bound journal and durable source copies. The existing controller can
/// continue while the OS schedules this Dart isolate; runtime owns native service.
/// Never deletes originals.
class SharedMediaTransfers extends ChangeNotifier {
  SharedMediaTransfers({required this.owner, required this.api, required this.isCurrent,
    required this.networkAllowed, Future<Directory> Function()? directory,
    Future<void> Function(Duration)? delay, this.automaticRecovery = false, this.loadDuplicateIndex}) : _directory = directory ?? getApplicationSupportDirectory,
      _delay = delay ?? ((duration) => Future<void>.delayed(duration));
  final bool automaticRecovery;
  /// Re-read once per trip and drain, never once per chunk or file.
  final Future<TripMediaDuplicateIndex> Function(String trip, Map<String, ({int bytes, String digest})> local)? loadDuplicateIndex;
  final Map<String, TripMediaDuplicateIndex> _duplicateIndexes = {};
  Map<String, ({int bytes, String digest})> get confirmedFingerprints => {
    for (final job in _jobs)
      if (job.state == 'complete' && job.assetId != null && job.digest != null)
        job.assetId!: (bytes: job.bytes, digest: job.digest!),
  };
  bool _cleaningCancellation = false;
  Future<void> _saveTail = Future<void>.value();
  bool get canCancel => _current && loaded && (!busy || _processingQueue);
  bool get hasCancellableJobs => _jobs.any((j) => !j.terminal && !j.cancelRequested);
  Timer? _retryTimer;
  int _retryCount = 0;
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
  bool _processingQueue = false, _networkInterrupted = false;
  String? _networkWaitId;
  bool _retryNetwork = false;
  final Set<String> _focusBatches = {};
  bool get waitingForNetwork => _networkWaitId != null || _networkInterrupted;
  bool get queueRunning => _processingQueue;
  bool get recoveryPending => _retryTimer != null;
  bool get automaticPending => !_paused && _jobs.any((j) => !j.terminal && j.autoContinue);
  bool get canResumeQueue => loaded && !busy && _jobs.any((j) => j.state == 'queued' || j.state == 'paused' || j.state == 'failed');
  List<SharedTransfer> get summaryJobs {
    final ids = {..._focusBatches, ..._jobs.where((j) => !j.terminal).map((j) => j.batchId)};
    if (ids.isEmpty && _jobs.isNotEmpty) ids.add(_jobs.last.batchId);
    return List.unmodifiable(_jobs.where((j) => ids.contains(j.batchId)));
  }
  SharedQueueSummary get summary => SharedQueueSummary(summaryJobs);
  String? message;
  int? availableBytes;
  bool quotaKnown = false;
  File? _journal;
  SharedTransfer? active;

  SharedTransfer? _findJob(String? id) {
    for (final job in _jobs) {
      if (job.id == id) return job;
    }
    return null;
  }

  bool get _current => !_disposed && isCurrent();
  void _emit() { if (_current) notifyListeners(); }
  void _check() {
    if (!_current) throw ApiException('Brukerøkten er endret.', code: 'session_changed');
    if (!_cleaningCancellation && active?.cancelRequested == true) throw const _CancellationRequested();
    if (_paused) throw const _TransferPaused('Overføringen er satt på pause.');
    if (_networkInterrupted) throw const _NetworkPaused('Venter på nettverk.');
  }
  Future<void> _network(bool wifiOnly) async {
    _check();
    final allowed = await networkAllowed(wifiOnly);
    _check();
    if (!allowed) throw _NetworkPaused(wifiOnly ? 'Venter på Wi-Fi.' : 'Venter på nettverk.');
  }
  void setForeground(bool foreground) {
    // Lifecycle transitions alone are not a manual pause. The OS may suspend
    // the isolate; the journal and staged files survive process termination.
    if (foreground && waitingForNetwork && !_paused) {
      _retryNetwork = true;
      if (!busy) unawaited(_resumeAfterNetwork());
    }
  }
  void pause() {
    final wasWaiting = waitingForNetwork;
    _retryTimer?.cancel(); _retryTimer = null;
    for (final job in _jobs) { job.autoContinue = false; }
    _paused = true;
    _networkWaitId = null;
    _networkInterrupted = false;
    _retryNetwork = false;
    api.abort();
    if (automaticRecovery && !busy && loaded && _journal != null && _current) {
      unawaited(_persistPause());
    }
    if (wasWaiting && !busy) {
      message = 'Køen er satt på pause.';
      _emit();
    }
  }

  Future<void> _persistPause() async {
    if (_operationActive || !_current) return;
    _operationActive = true; busy = true; _emit();
    try { await _save(); } catch (_) { loaded = false; message = 'Kunne ikke lagre pause.'; }
    finally { busy = false; _operationActive = false; _emit(); }
  }

  /// Only a running queue interrupted by connectivity is auto-resumed.
  /// A deliberate pause, logout, or route disposal never arms it.
  void networkChanged({required bool connected, required bool wifi}) {
    if (!_current || _paused) return;
    final job = active ?? _findJob(_networkWaitId);
    if (job == null) return;
    final allowed = connected && (!job.wifiOnly || wifi);
    if (!allowed && _processingQueue && busy && active != null) {
      _retryNetwork = false;
      _networkInterrupted = true;
      api.abort();
    } else if (allowed && waitingForNetwork) {
      _retryNetwork = true;
      if (!busy) unawaited(_resumeAfterNetwork());
    }
  }

  Future<void> _resumeAfterNetwork() async {
    if (!_retryNetwork || busy || !_current || _paused) return;
    _retryNetwork = false;
    final id = _networkWaitId;
    if (id == null) return;
    final job = _findJob(id);
    if (job == null || job.terminal) {
      _networkWaitId = null;
      _emit();
      return;
    }
    bool allowed;
    try { allowed = await networkAllowed(job.wifiOnly); }
    catch (_) { return; }
    if (!allowed || busy || !_current || _paused || _networkWaitId != id) return;
    await _resumeAutomatic(id);
  }

  Future<void> _resumeAutomatic([String? first]) => _run(() async {
    final pending = _jobs.where((j) => !j.terminal && j.autoContinue).toList();
    if (first != null) pending.sort((a, b) => (a.id == first ? 0 : 1).compareTo(b.id == first ? 0 : 1));
    await _drain(pending);
  });

  Future<void> restoreAutomaticQueue() async {
    if (!automaticRecovery || !_current) return;
    await load();
    if (loaded && automaticPending) await _resumeAutomatic();
  }

  void _scheduleRecovery() {
    if (!automaticRecovery || !_current || _paused || _retryTimer != null) return;
    final seconds = min(300, 5 * (1 << min(_retryCount++, 6)));
    _retryTimer = Timer(Duration(seconds: seconds), () {
      _retryTimer = null;
      if (!_current || _paused) return;
      if (busy) { _scheduleRecovery(); return; }
      unawaited(_resumeAutomatic());
    });
  }

  Directory get _stageDir => Directory('${_journal!.path}.sources');
  File _stagedFile(SharedTransfer job) => File('${_stageDir.path}/${job.id}.media');
  Future<void> _removeStaged(SharedTransfer job) async {
    if (!job.staged) return;
    try {
      final file = _stagedFile(job);
      if (await file.exists()) await file.delete();
    } on FileSystemException { /* retry cleanup on next journal load */ }
  }

  Future<void> _stage(SharedTransfer job) async {
    await _stageDir.create(recursive: true);
    final target = _stagedFile(job);
    final temp = File('${target.path}.tmp');
    try {
      var bytes = 0;
      final sink = temp.openWrite();
      try {
        await sink.addStream(File(job.path).openRead().map((chunk) {
          _check();
          bytes += chunk.length;
          if (bytes > job.bytes) throw const _FileIssue('Kildefilen er endret.');
          return chunk;
        }));
        await sink.flush();
      } finally { await sink.close(); }
      _check();
      if (bytes != job.bytes) throw const _FileIssue('Kildefilen er endret.');
      await temp.rename(target.path);
      job.staged = true;
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<void> _read() async {
    await _saveTail;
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
    // Only clean files in this account's dedicated staging directory after a
    // successfully validated journal read, under the single-operation lock.
    if (await _stageDir.exists()) {
      final keep = existing.where((j) => j.staged && !j.terminal).map((j) => _stagedFile(j).path).toSet();
      try {
        await for (final entity in _stageDir.list(followLinks: false)) {
          if (entity is File && !keep.contains(entity.path)) await entity.delete();
        }
      } on FileSystemException { /* do not block a valid queue on cleanup */ }
    }
    loaded = true;
  }
  Future<void> _save() {
    // A cancel tap can arrive during an acknowledgement write. Serialize the
    // atomic journal replacements and never let an older snapshot overwrite it.
    final write = _saveTail.then((_) => _writeJournal());
    _saveTail = write.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return write;
  }
  Future<void> _writeJournal() async {
    // Save only the original owner's journal, including acknowledgement received
    // immediately before logout. No auth token or provider credentials stored.
    final target = _journal!;
    final temp = File('${target.path}.tmp');
    try {
      await temp.writeAsString(jsonEncode({'version': 1, 'owner': owner, 'jobs': _jobs.map((j) => j.toJson()).toList()}), flush: true);
      await temp.rename(target.path);
    } catch (_) {
      throw const _JournalFailure();
    }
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
    _retryTimer?.cancel(); _retryTimer = null;
    busy = true; _paused = false; _networkInterrupted = false; message = null;
    _emit();
    try {
      try { await _read(); } catch (_) { loaded = false; rethrow; }
      _check();
      await body();
    } catch (error) {
      message = _explain(error);
      if (error is _JournalFailure) loaded = false;
    }
    finally {
      if (_paused && loaded && _current) {
        for (final job in _jobs) { job.autoContinue = false; }
        try { await _save(); } catch (_) { loaded = false; message = 'Kunne ikke lagre pause.'; }
      }
      active = null; _processingQueue = false; _networkInterrupted = false;
      busy = false; _operationActive = false; _emit();
      if (_retryNetwork) unawaited(_resumeAfterNetwork());
      if (automaticRecovery && loaded && automaticPending && _retryTimer == null) _scheduleRecovery();
    }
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
      String? stageId, required bool wifiOnly, void Function()? onAccepted}) async {
    var accepted = false;
    await _run(() async {
      if (tripId.trim().isEmpty || files.isEmpty) throw StateError('Velg tur og medier.');
      final batch = <SharedTransfer>[];
      final batchId = _uuid();
      final seen = <String>{};
      var ignored = 0;
      for (final file in files) {
        if (file.bytes <= 0 || !seen.add(file.path) ||
            _jobs.any((job) => !job.terminal && job.path == file.path && job.tripId == tripId && job.stageId == stageId)) {
          ignored++;
          continue;
        }
        final mime = sharedMediaMime(file.name);
        final job = SharedTransfer(id: _uuid(), path: file.path, name: file.name, bytes: file.bytes,
          mime: mime ?? 'application/octet-stream', tripId: tripId, tripName: tripName,
          stageId: stageId, wifiOnly: wifiOnly, batchId: batchId);
        if (!_validFile(job)) {
          job.state = 'failed';
          job.notice = 'Filformat eller filnavn støttes ikke av GoVia.';
        }
        job.autoContinue = job.state == 'queued';
        batch.add(job);
      }
      if (batch.isEmpty) throw const _TransferPaused('Ingen nye gyldige filer. Se eksisterende overføringer.');
      // Stage the entire accepted batch before its durable journal commit.
      // No network or reservation is needed to accept an offline batch.
      try {
        for (final job in batch.where((j) => j.state == 'queued')) {
          // A missing/changed source is file-specific; a staging write failure
          // (e.g. full disk) rejects the batch rather than claiming durability.
          final source = File(job.path);
          if (!await source.exists() || await source.length() != job.bytes) {
            job.state = 'failed'; job.autoContinue = false;
            job.notice = 'Kildefilen er ikke tilgjengelig eller er endret.';
            continue;
          }
          await _stage(job);
        }
        _check();
        _jobs.addAll(batch);
        await _save();
      } catch (_) {
        _jobs.removeWhere(batch.contains);
        for (final job in batch) { await _removeStaged(job); }
        rethrow;
      }
      accepted = true;
      _focusBatches..clear()..add(batchId);
      _emit();
      onAccepted?.call();
      await _drain(batch.where((job) => job.state == 'queued').toList());
      final count = batch.where((job) => job.state == 'complete').length;
      final duplicates = batch.where((job) => job.state == 'duplicate').length;
      final result = '$count av ${batch.length} valgte filer fullført.${duplicates == 0 ? '' : ' $duplicates allerede lastet opp.'}';
      final skipped = ignored == 0 ? '' : ' $ignored filer var allerede i kø eller ugyldige.';
      message = '$result$skipped${message == null ? '' : ' $message'}';
      _emit();
    });
    return accepted;
  }

  bool _validFile(SharedTransfer job) => sharedMediaMime(job.name) == job.mime &&
      job.name.trim().isNotEmpty && job.name.length <= 255 && !RegExp(r'[\x00-\x1f\x7f]').hasMatch(job.name);

  Future<void> _drain(List<SharedTransfer> pending) async {
    _processingQueue = true;
    _duplicateIndexes.clear();
    final cancellationAttempted = <String>{};
    _networkWaitId = null;
    _focusBatches.addAll(pending.map((j) => j.batchId));
    for (final job in pending) {
      if (job.terminal) continue;
      if (!_current || _paused) break;
      final outcome = job.cancelRequested ? _QueueOutcome.cancelRequested : await _execute(job);
      if (job.cancelRequested && !job.terminal && _current && !_paused && loaded) {
        cancellationAttempted.add(job.id);
        final cancelled = await _cancelJob(job);
        if (cancelled == _QueueOutcome.blocked || !loaded) break;
        continue;
      }
      if (!loaded || outcome == _QueueOutcome.blocked || _paused) break;
    }
    // A cancellation can target another batch or an earlier failed file.
    final remainingCancellations = _jobs.where((j) => j.cancelRequested && !j.terminal && !cancellationAttempted.contains(j.id)).toList();
    for (final job in remainingCancellations) {
      if (!_current || _paused || !loaded) break;
      await _cancelJob(job);
    }
    active = null;
    _processingQueue = false;
    _emit();
  }

  Future<void> resume(String id) => _run(() async {
    final job = _jobs.firstWhere((j) => j.id == id);
    if (!job.terminal) {
      _focusBatches.clear();
      final pending = [job, ..._jobs.where((j) => j.id != id && j.state == 'queued')];
      for (final item in pending) { item.autoContinue = true; }
      await _save();
      await _drain(pending);
    }
  });

  /// Explicit retry of unfinished jobs; each is attempted at most once per pass.
  Future<void> resumeQueue() => _run(() async {
    _focusBatches.clear();
    final pending = _jobs.where((j) => !j.terminal).toList();
    for (final job in pending) { job.autoContinue = true; }
    await _save();
    await _drain(pending);
  });

  Future<void> discard(String id) => _requestCancellation({id});
  Future<void> discardAll() => _requestCancellation(_jobs.where((j) => !j.terminal).map((j) => j.id).toSet());

  Future<void> _requestCancellation(Set<String> ids) async {
    if (!canCancel || ids.isEmpty) return;
    Future<List<SharedTransfer>> mark() async {
      final selected = _jobs.where((j) => ids.contains(j.id) && !j.terminal).toList();
      for (final job in selected) {
        job.cancelRequested = true;
        job.autoContinue = true;
        job.notice = 'Avbryter – avventer bekreftet opprydding.';
      }
      await _save();
      _emit();
      return selected;
    }
    if (busy) {
      try {
        final selected = await mark();
        if (!_cleaningCancellation && selected.contains(active) && active?.cancelRequested == true) {
          api.abort();
        }
      } catch (_) {
        message = 'Kunne ikke lagre avbruddet. Kontroller overføringen.';
        _emit();
      }
      return;
    }
    await _run(() async {
      final selected = await mark();
      for (final job in selected) {
        if (!_current || _paused || !loaded) break;
        await _cancelJob(job);
      }
    });
  }

  Future<_QueueOutcome> _cancelJob(SharedTransfer job) async {
    active = job;
    _cleaningCancellation = true;
    try {
      // The cancellation intent is durable before any network cleanup. A lost
      // reserve response is reconciled with the original idempotency key;
      // never send blocks or finalize a cancelled job.
      await _save();
      if (job.assetId == null && job.reserveAttempted) {
        final reservation = await _call(job.wifiOnly, 'POST', MediaBackendContract.routes['reserve']!, json: job.draft);
        final id = reservation['assetId'];
        if (id is! String || !_uuidPattern.hasMatch(id) || !const {'server', 'tus'}.contains(reservation['uploadMode'])) {
          throw ApiException('Ugyldig reservasjonsrespons.');
        }
        job.assetId = id;
        await _save();
      }
      if (job.assetId != null) {
        final status = await _status(job);
        if (status['ready'] == true) {
          await _complete(job);
          return _QueueOutcome.completed;
        }
        final data = await _call(job.wifiOnly, 'DELETE', _route(job, 'discard'));
        if (data['discarded'] != true) throw ApiException('Serveren har ikke bekreftet opprydding.');
      }
      if (_networkWaitId == job.id) _networkWaitId = null;
      job.state = 'cancelled'; job.autoContinue = false; job.cancelRequested = false; job.notice = null;
      quotaKnown = false;
      await _save();
      await _removeStaged(job);
      _emit();
      return _QueueOutcome.skipped;
    } catch (error) {
      job.state = 'paused';
      job.cancelRequested = true;
      if (error is _JournalFailure) loaded = false;
      final network = error is _NetworkPaused || _networkInterrupted;
      final retry = network || _recoverable(error) || (error is ApiException && const {429, 500}.contains(error.statusCode));
      job.autoContinue = retry && !_paused && _current;
      job.notice = 'Avbrutt lokalt. Serveropprydding gjenstår: ${_explain(error)}';
      message = job.notice;
      if (network) _networkWaitId = job.id;
      try { await _save(); } catch (_) { loaded = false; }
      _emit();
      if (!loaded) return _QueueOutcome.blocked;
      if (retry) _scheduleRecovery();
      return _QueueOutcome.skipped;
    } finally {
      _cleaningCancellation = false;
    }
  }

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
    if (_networkWaitId == job.id) _networkWaitId = null;
    job.offset = job.bytes; job.state = 'complete'; job.autoContinue = false; job.cancelRequested = false; job.notice = null;
    _retryCount = 0;
    try { await _save(); } catch (_) { job.state = 'paused'; rethrow; }
    await _removeStaged(job);
    if (job.digest != null) _duplicateIndexes[job.tripId]?.add(job.bytes, job.digest!);
    quotaKnown = false;
    _emit();
  }

  Future<_QueueOutcome> _execute(SharedTransfer job) async {
    active = job;
    job.notice = null;
    try {
      if (!_validFile(job)) throw const _FileIssue('Filformat eller filnavn støttes ikke av GoVia.');
      await _network(job.wifiOnly);
      _check();
      final contract = await api.discover();
      _check();
      if (!contract.mimeTypes.contains(job.mime)) throw const _FileIssue('Filformatet støttes ikke.');
      if (job.assetId != null) {
        final existing = await _status(job);
        if (existing['ready'] == true) { await _complete(job); return _QueueOutcome.completed; }
        // All bytes are already on the server; the persisted hash is enough
        // to verify/finalize even if the picker cache has been evicted.
        if (job.offset == job.bytes && job.digest != null) {
          await _finish(job);
          return _QueueOutcome.completed;
        }
      }
      job.state = 'preparing'; _emit();
      // Legacy journals and previously missing files become durable on retry.
      if (!job.staged) {
        await _stage(job);
        await _save();
      }
      final file = job.staged ? _stagedFile(job) : File(job.path);
      if (await file.length() != job.bytes) throw const _FileIssue('Kildefilen er endret. Ikke opprett ny reservasjon.');
      // Bind the complete original to this request, without buffering the file.
      final digest = await sha256.bind(file.openRead().map((bytes) { _check(); return bytes; })).first;
      _check();
      if (job.digest != null && job.digest != digest.toString()) throw const _FileIssue('Kildefilen er endret. Kan ikke fortsette samme overføring.');
      job.digest = digest.toString();
      await _save();
      if (job.assetId == null) {
        if (!job.reserveAttempted && loadDuplicateIndex != null) {
          var index = _duplicateIndexes[job.tripId];
          if (index == null) {
            try {
              index = await loadDuplicateIndex!(job.tripId, confirmedFingerprints);
            } catch (_) {
              // Do not invent a match or disable a working upload protocol if
              // a read-only registry is unavailable. Same-pass matches remain
              // exact; the UI discloses incomplete registry coverage.
              index = TripMediaDuplicateIndex();
            }
            _check();
            _duplicateIndexes[job.tripId] = index;
          }
          _check();
          if (index.contains(job.bytes, job.digest!)) {
            job.state = 'duplicate'; job.autoContinue = false;
            job.notice = 'Allerede lastet opp til denne turen.';
            await _save();
            await _removeStaged(job);
            _emit();
            return _QueueOutcome.skipped;
          }
        }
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
      if (status['ready'] == true) { await _complete(job); return _QueueOutcome.completed; }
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
          if (bytes.length != count) throw const _FileIssue('Kildefilen ble endret under overføring.');
          try {
            final ack = await _call(job.wifiOnly, 'PUT', _route(job, 'chunk', before), bytes: bytes);
            if (ack['total'] != job.bytes || ack['offset'] != before + count) throw ApiException('Ugyldig blokkbekreftelse.', code: 'transfer_ack_unknown');
            job.offset = before + count;
          } catch (error) {
            if (!_recoverable(error)) rethrow;
            _check();
            await _delay(const Duration(seconds: 2));
            status = await _status(job); // never assume bytes were accepted
            if (status['ready'] == true) { await _complete(job); return _QueueOutcome.completed; }
            if (job.offset < before || job.offset > before + count) throw ApiException('Uventet serverposisjon.');
            if (job.offset == before && ++noProgress >= 3) rethrow;
          }
          if (job.offset > before) noProgress = 0;
          await _save(); _emit();
        }
      } finally { await handle.close(); }
      await _finish(job);
      return _QueueOutcome.completed;
    } catch (error) {
      if (job.cancelRequested && _current && error is! _JournalFailure) {
        return _QueueOutcome.cancelRequested;
      }
      // A transport error may arrive just before the connectivity event.
      var networkLost = false;
      if (_current && !_paused && (error is SocketException || error is http.ClientException || error is TimeoutException)) {
        try { networkLost = !await networkAllowed(job.wifiOnly); } catch (_) { /* keep the original error */ }
      }
      if (job.cancelRequested && _current && error is! _JournalFailure) {
        return _QueueOutcome.cancelRequested;
      }
      final stopped = _paused || !_current;
      final network = !stopped && (_networkInterrupted || networkLost || error is _NetworkPaused);
      // Only explicitly file-specific errors are safe to bypass. Unknown API,
      // quota, authorization and storage failures stop the whole queue.
      final isolated = !stopped && !network && (error is _FileIssue || error is FileSystemException ||
          (error is ApiException && (error.statusCode == 413 || const {
            'unsupported_media_type', 'media_mime_mismatch', 'invalid_media_filename', 'invalid_media_size',
            'transfer_integrity', 'transfer_expired',
          }.contains(error.code))));
      job.state = stopped || network || (error is _TransferPaused && (error is! _FileIssue || job.digest != null))
          ? 'paused' : 'failed';
      job.notice = stopped ? 'Overføringen er satt på pause.' : network
          ? (job.wifiOnly ? 'Venter på Wi-Fi.' : 'Venter på nettverk.') : _explain(error);
      message = job.notice;
      final retry = !stopped && !isolated && !network && (_recoverable(error) || error is _VerificationPending ||
          (error is ApiException && const {429, 500}.contains(error.statusCode)));
      if (network) _networkWaitId = job.id;
      if (automaticRecovery && retry) { job.state = 'paused'; job.notice = 'Midlertidig feil. Prøver automatisk igjen.'; message = job.notice; }
      if (!network && !(automaticRecovery && retry)) {
        job.autoContinue = false;
        if (!isolated) { for (final item in _jobs) { item.autoContinue = false; } }
      }
      try { await _save(); } catch (_) {
        message = 'Kunne ikke lagre journalen. Kontroller serverstatus før ny overføring.';
        loaded = false;
        _networkWaitId = null;
        return _QueueOutcome.blocked;
      } finally { _emit(); }
      if (error is _JournalFailure) {
        loaded = false;
        _networkWaitId = null;
        return _QueueOutcome.blocked;
      }
      if (automaticRecovery && (retry || network)) _scheduleRecovery();
      return isolated ? _QueueOutcome.skipped : _QueueOutcome.blocked;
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
      if (status['verifying'] != true) throw const _VerificationPending('Ferdigstilling er ikke bekreftet. Fortsett for å kontrollere status.');
      await _delay(const Duration(seconds: 2));
    }
    throw const _VerificationPending('Serveren verifiserer fortsatt. Fortsett for å kontrollere status.');
  }

  bool _recoverable(Object e) => e is TimeoutException || e is SocketException || e is http.ClientException ||
      (e is ApiException && (e.code == 'transfer_offset_mismatch' || e.code == 'transfer_ack_unknown' ||
        e.code == 'transfer_not_started' || e.statusCode == 502 || e.statusCode == 503 || e.statusCode == 504));

  String _explain(Object error) {
    if (error is _TransferPaused) return error.message;
    if (error is _JournalFailure) return 'Kunne ikke lagre overføringsjournalen. Kontroller serverstatus før ny overføring.';
    if (error is FileSystemException) return 'Kunne ikke lese eller lagre kildefilen. Kontroller lokal lagringsplass.';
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
  void dispose() { _disposed = true; _retryTimer?.cancel(); api.abort(); super.dispose(); }
}

class _CancellationRequested implements Exception {
  const _CancellationRequested();
}

class _TransferPaused implements Exception {
  const _TransferPaused(this.message);
  final String message;
}

class _NetworkPaused extends _TransferPaused {
  const _NetworkPaused(super.message);
}

class _FileIssue extends _TransferPaused {
  const _FileIssue(super.message);
}

class _JournalFailure implements Exception {
  const _JournalFailure();
}

class _VerificationPending extends _TransferPaused {
  const _VerificationPending(super.message);
}
