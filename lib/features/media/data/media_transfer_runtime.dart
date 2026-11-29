import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';

import '../../auth/auth_service.dart';
import 'shared_media_api.dart';
import 'media_gallery.dart';
import 'shared_media_transfers.dart';

/// Owns the single existing transfer engine for the authenticated app session.
class MediaTransferRuntime {
  MediaTransferRuntime({required this.auth, required this.generation});
  final AuthService auth;
  final int Function() generation;
  static const _channel = MethodChannel('no.govia.mobile/media_transfer_runtime');
  SharedMediaTransfers? _controller;
  SharedMediaApi? _registryApi;
  StreamSubscription<List<ConnectivityResult>>? _network;
  bool _serviceRequested = false;
  bool _idleReported = false;
  int _lastProgress = -1;
  SharedMediaTransfers? get controller => _controller;

  void accountChanged() {
    dispose();
    final owner = auth.user?.id;
    if (owner == null) {
      if (Platform.isAndroid) unawaited(_notify('stop', 0));
      return;
    }
    final session = generation();
    bool current() => auth.user?.id == owner && generation() == session;
    final registry = SharedMediaApi(isCurrent: current, token: (refresh) => auth.mediaAccessToken(owner, refresh: refresh));
    _registryApi = registry;
    final gallery = MediaGallery(owner: owner, api: registry, isCurrent: current);
    final engine = SharedMediaTransfers(owner: owner, isCurrent: current,
      automaticRecovery: true,
      loadDuplicateIndex: (trip, local) => gallery.duplicateIndex(trip, local: local),
      api: SharedMediaApi(isCurrent: current, token: (refresh) => auth.mediaAccessToken(owner, refresh: refresh)),
      networkAllowed: (wifiOnly) async {
        final results = await Connectivity().checkConnectivity();
        return wifiOnly ? results.contains(ConnectivityResult.wifi) : results.any((r) => r != ConnectivityResult.none);
      });
    _controller = engine;
    engine.addListener(_changed);
    _network = Connectivity().onConnectivityChanged.listen((results) {
      engine.networkChanged(connected: results.any((r) => r != ConnectivityResult.none), wifi: results.contains(ConnectivityResult.wifi));
    }, onError: (Object _) {});
    unawaited(engine.restoreAutomaticQueue());
  }

  void foregroundChanged(bool foreground) {
    _controller?.setForeground(foreground);
    if (foreground) { _lastProgress = -1; _changed(); }
  }

  void _changed() {
    final engine = _controller;
    if (!Platform.isAndroid || engine == null) return;
    final running = engine.queueRunning || engine.automaticPending;
    if (running) _idleReported = false;
    final progress = (engine.summary.fraction * 100).round().clamp(0, 100).toInt();
    if (running && (!_serviceRequested || progress != _lastProgress)) {
      _serviceRequested = true; _lastProgress = progress;
      unawaited(_notify('update', progress));
    } else if (!running && engine.loaded && !engine.busy && !_idleReported) {
      // Only disarm after the journal has been read or the pause committed.
      _idleReported = true; _serviceRequested = false; _lastProgress = -1;
      unawaited(_notify('stop', 0));
    }
  }

  Future<void> _notify(String action, int progress) async {
    try { await _channel.invokeMethod<void>(action, {'progress': progress}); }
    on PlatformException { /* OS may reject a background start. Journal stays durable. */
      if (action == 'update') { _serviceRequested = false; _lastProgress = -1; }
    }
    on MissingPluginException { /* non-native test host */ }
  }

  void dispose() {
    unawaited(_network?.cancel()); _network = null;
    _controller?.removeListener(_changed);
    _controller?.dispose(); _controller = null;
    _registryApi?.abort(); _registryApi = null;
    if (_serviceRequested) unawaited(_notify('stop', 0));
    _serviceRequested = false; _idleReported = false; _lastProgress = -1;
  }
}
