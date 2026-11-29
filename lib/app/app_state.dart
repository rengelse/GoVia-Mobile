import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../core/network/media_backend_contract.dart';
import '../core/storage/local_store.dart';
import '../domain/models.dart';
import '../features/auth/auth_service.dart';
import '../features/notifications/data/notification_repository.dart';
import '../features/notifications/data/cloud_notification_mapper.dart';
import '../features/notifications/data/platform_notice_mapper.dart';
import '../features/notifications/domain/platform_operations_notice.dart';
import '../features/weather/data/trip_weather_parser.dart';
import '../features/notifications/domain/govia_notification.dart';

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState({required this.auth, required this.api, required this.store}) : notificationRepository = NotificationRepository(store) {
    WidgetsBinding.instance.addObserver(this);
    _authSubscription = auth.authChanges?.listen((_) {
      _handlePlatformUserChange();
    });
  }
  final AuthService auth;
  final ApiClient api;
  final LocalStore store;
  final NotificationRepository notificationRepository;

  // Invalidates account-bound media drafts even if an observed sign-out is
  // immediately followed by signing in with the same user.
  int get mediaWorkspaceSessionGeneration => _platformNoticeGeneration;

  Future<MediaBackendContract> discoverMediaBackend() =>
      MediaBackendContract.discover(api, () => auth.user?.id);
  // Read-only workspace selectors. Do not merge unscoped local trip snapshots
  // or change activeTrip/navigation state. Authorization for uploads remains server-side.
  Future<List<Trip>> loadMediaWorkspaceTrips(String userId) async {
    if (_isDisposed || !auth.signedIn || auth.user?.id != userId) {
      throw StateError('Økten er endret.');
    }
    final result = await api.domain('trip', 'listForUser', const []);
    if (_isDisposed || !auth.signedIn || auth.user?.id != userId) {
      throw StateError('Økten er endret.');
    }
    final byId = <String, Trip>{};
    for (final row in _unwrapList(result)) {
      final id = (row['id'] ?? row['trip_id'] ?? '').toString().trim();
      if (id.isNotEmpty) {
        byId[id] = _tripFromLooseJson({...row, 'id': id}, includeLocalCompletion: false);
      }
    }
    return List<Trip>.unmodifiable(byId.values);
  }

  Future<List<Stage>> loadMediaWorkspaceStages(String userId, String tripId) async {
    if (_isDisposed || !auth.signedIn || auth.user?.id != userId || tripId.isEmpty) {
      throw StateError('Økten eller turen er endret.');
    }
    final result = await api.domain('stage', 'listForTrip', [tripId]);
    if (_isDisposed || !auth.signedIn || auth.user?.id != userId) {
      throw StateError('Økten er endret.');
    }
    final byId = <String, Stage>{};
    for (final row in _unwrapList(result)) {
      final id = (row['id'] ?? row['stage_id'] ?? '').toString().trim();
      if (id.isNotEmpty) {
        byId[id] = _stageFromLooseJson({...row, 'id': id});
      }
    }
    return byId.values.toList(growable: false)
      ..sort((a, b) => a.day != b.day ? a.day.compareTo(b.day) : a.order.compareTo(b.order));
  }

  StreamSubscription<dynamic>? _authSubscription;
  Timer? _platformNoticePollTimer;
  String? _platformNoticeUserId;
  int _platformNoticeGeneration = 0;
  int? _platformRequestGeneration;
  bool _isDisposed = false;
  List<PlatformOperationsNotice> _platformNotices = const [];
  Map<String, Map<String, dynamic>> _platformNoticeStates = const {};
  String? platformNoticeError;

  PlatformOperationsNotice? get activePlatformNotice {
    if (auth.user?.id != _platformNoticeUserId) return null;
    final latest = PlatformOperationsNotice.latestMobile(_platformNotices);
    if (latest == null || !latest.isActiveAt(DateTime.now())) return null;
    if (_platformNoticeStates[latest.id]?['dismissed_at'] != null) return null;
    return latest;
  }


  bool loading = true;
  bool offline = false;
  String? error;
  int shellIndex = 0;
  Trip? activeTrip;
  List<Trip> trips = const [];
  List<ChatMessage> messages = const [];
  List<PoiItem> pois = const [];
  List<WeatherPoint> weather = const [];
  TripWeatherDay? mapWeather;
  bool mapWeatherLoading = false;
  String? mapWeatherMessage;
  String mapWeatherLocation = 'Kartområdet';
  GeoPoint? _mapWeatherPoint;
  DateTime? _mapWeatherFetchedAt;
  GeoPoint? _mapWeatherRequestPoint;
  int _mapWeatherGeneration = 0;
  bool weatherLoading = false;
  String? weatherMessage;
  String? weatherProviderLabel;
  DateTime? weatherGeneratedAt;
  DateTime? weatherForecastDate;
  String? weatherTripId;
  List<PublishedRoute> publishedRoutes = const [];
  List<PublishedRoute> myPublishedRoutes = const [];
  List<GoViaNotification> notifications = const [];
  UserProfile? profile;
  bool profileLoading = false;
  String appThemeMode = 'dark';
  String androidAutoThemeMode = 'system';
  String navigationLanguage = 'auto';
  String? chatConversationId;
  bool chatLoading = false;

  static const MethodChannel _carChannel = MethodChannel('no.govia.mobile/car');
  bool _carSyncQueued = false;
  String? _lastAndroidAutoStateJson;

  bool get signedIn => auth.signedIn || (AppConfig.devSeed && !auth.configured);
  int get unreadNotificationCount => notifications.where((item) => !item.isRead).length;

  void _scheduleAndroidAutoSync() {
    if (loading || _carSyncQueued) return;
    _carSyncQueued = true;
    scheduleMicrotask(() async {
      try {
        await _syncAndroidAutoState();
      } finally {
        _carSyncQueued = false;
      }
    });
  }

  Future<int> _importAndroidAutoRecordings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return 0;
    try {
      final raw = await _carChannel.invokeMethod<String>('drainRecordedRides');
      if (raw == null || raw.isEmpty) return 0;
      final decoded = jsonDecode(raw);
      if (decoded is! List || decoded.isEmpty) return 0;
      final imported = <Trip>[];
      for (final item in decoded.whereType<Map>()) {
        final row = Map<String, dynamic>.from(item);
        final rawPoints = row['points'];
        if (rawPoints is! List || rawPoints.length < 2) continue;
        final geometry = rawPoints.whereType<List>().where((p) => p.length >= 2).map((p) {
          final lon = p[0]; final lat = p[1];
          if (lon is! num || lat is! num) return null;
          return GeoPoint(lon: lon.toDouble(), lat: lat.toDouble());
        }).whereType<GeoPoint>().toList(growable: false);
        if (geometry.length < 2) continue;
        final startedAt = DateTime.fromMillisecondsSinceEpoch((row['startedAt'] as num? ?? DateTime.now().millisecondsSinceEpoch).round());
        final endedAt = DateTime.fromMillisecondsSinceEpoch((row['endedAt'] as num? ?? startedAt.millisecondsSinceEpoch).round());
        var distance = 0.0;
        for (var i = 1; i < geometry.length; i++) {
          distance += _distanceMeters(geometry[i - 1], geometry[i]);
        }
        final id = row['id']?.toString() ?? 'car-recording-${startedAt.microsecondsSinceEpoch}';
        final routeId = '$id-route';
        final durationSeconds = endedAt.difference(startedAt).inSeconds.clamp(0, 7 * 24 * 3600).toInt();
        final stage = Stage(
          id: '$id-stage', day: 0, order: 0,
          start: 'Opptak start', end: 'Opptak slutt',
          transport: profile?.preferredTransport ?? StageTransport.motorcycle,
          distanceMeters: distance.round(),
          durationSeconds: durationSeconds,
          routeCandidates: [RouteCandidate(id: routeId, name: 'Opptatt rute', distanceMeters: distance.round(), durationSeconds: durationSeconds, geometry: geometry, official: true)],
          officialRouteId: routeId,
        );
        imported.add(Trip(
          id: id,
          name: 'Opptatt tur ${startedAt.day.toString().padLeft(2, '0')}.${startedAt.month.toString().padLeft(2, '0')}.${startedAt.year}',
          startDate: startedAt,
          endDate: endedAt,
          start: stage.start,
          end: stage.end,
          status: TripStatus.completed,
          stages: [stage],
        ));
      }
      if (imported.isEmpty) return 0;
      for (final trip in imported) {
        trips = [trip, ...trips.where((existing) => existing.id != trip.id)];
        final snapshots = store.readJson('completed_trip_snapshots') ?? <String, dynamic>{};
        snapshots[trip.id] = _tripToSnapshot(trip);
        await store.writeJson('completed_trip_snapshots', snapshots);
        await addNotification(GoViaNotification(
          id: 'recording-imported-${trip.id}',
          type: GoViaNotificationType.trip,
          title: 'Turoptak lagret',
          body: '${trip.name} er lagt til i historikken.',
          createdAt: trip.endDate,
          target: GoViaNotificationTarget(type: GoViaNotificationTargetType.trip, tripId: trip.id),
        ));
      }
      return imported.length;
    } on MissingPluginException {
      // Android Auto bridge is unavailable on non-Android/test hosts.
      return 0;
    } catch (_) {
      // Never block app startup because of a malformed vehicle recording.
      return 0;
    }
  }

  double _distanceMeters(GeoPoint a, GeoPoint b) {
    const radius = 6371000.0;
    final p1 = a.lat * math.pi / 180;
    final p2 = b.lat * math.pi / 180;
    final dp = (b.lat - a.lat) * math.pi / 180;
    final dl = (b.lon - a.lon) * math.pi / 180;
    final h = math.sin(dp / 2) * math.sin(dp / 2) + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
    return 2 * radius * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }

  Future<bool> isRideRecording() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _carChannel.invokeMethod<bool>('isRideRecording') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> startRideRecording() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw StateError('Turoptak krever Android i denne versjonen.');
    }
    await _carChannel.invokeMethod<bool>('startRideRecording');
  }

  Future<int> stopRideRecordingAndImport() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return 0;
    await _carChannel.invokeMethod<bool>('stopRideRecording');
    // Stop/persist happens in the dedicated :car process. Poll the process-safe
    // bridge for the completed ride rather than trusting cross-process prefs.
    for (var attempt = 0; attempt < 25; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final imported = await _importAndroidAutoRecordings();
      if (imported > 0) {
        notifyListeners();
        _scheduleAndroidAutoSync();
        return imported;
      }
    }
    notifyListeners();
    return 0;
  }

  Future<void> importPendingRideRecordings() async {
    await _importAndroidAutoRecordings();
    notifyListeners();
  }

  Future<void> setNavigationLanguage(String language) async {
    if (!const {'auto', 'nb', 'en'}.contains(language)) return;
    navigationLanguage = language;
    await store.writeString('navigation_language', language);
    notifyListeners();
    _scheduleAndroidAutoSync();
  }

  Future<void> setAppThemeMode(String mode) async {
    if (!const {'system', 'light', 'dark'}.contains(mode)) return;
    appThemeMode = mode;
    await store.writeString('app_theme_mode', mode);
    notifyListeners();
  }

  Future<void> setAndroidAutoThemeMode(String mode) async {
    if (!const {'system', 'light', 'dark'}.contains(mode)) return;
    androidAutoThemeMode = mode;
    await store.writeString('android_auto_theme_mode', mode);
    notifyListeners();
    _scheduleAndroidAutoSync();
  }

  Future<void> _syncAndroidAutoState() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || loading) return;
    try {
      final accessToken = await auth.accessToken();
      final payload = <String, dynamic>{
        'version': 3,
        'apiBaseUrl': AppConfig.apiBaseUrl,
        if (accessToken != null && accessToken.isNotEmpty) 'accessToken': accessToken,
        'activeTripId': activeTrip?.id,
        'voiceEnabled': profile?.voiceEnabled ?? true,
        'navigationLanguage': navigationLanguage,
        'themeMode': androidAutoThemeMode,
        'trips': trips.map(_tripToCarJson).toList(growable: false),
        'pois': pois.map((poi) => {
          'id': poi.id,
          'name': poi.name,
          'category': poi.category,
          'distanceMeters': poi.distanceMeters,
        }).toList(growable: false),
      };
      final encoded = jsonEncode(payload);
      if (encoded == _lastAndroidAutoStateJson) return;
      await _carChannel.invokeMethod<void>('syncState', encoded);
      _lastAndroidAutoStateJson = encoded;
    } on MissingPluginException {
      // Android Auto bridge is Android-only and intentionally optional elsewhere.
    } catch (_) {
      // Car display sync must never block normal mobile operation.
    }
  }

  Map<String, dynamic> _tripToCarJson(Trip trip) => {
    'id': trip.id,
    'name': trip.name,
    'start': trip.start,
    'end': trip.end,
    'startDate': trip.startDate.toIso8601String(),
    'endDate': trip.endDate.toIso8601String(),
    'status': trip.status.name,
    'stages': trip.stages.map((stage) {
      final official = stage.routeCandidates.where((route) => route.id == stage.officialRouteId).firstOrNull
          ?? stage.routeCandidates.where((route) => route.official).firstOrNull
          ?? stage.routeCandidates.firstOrNull;
      return <String, dynamic>{
        'id': stage.id,
        'day': stage.day,
        'order': stage.order,
        'name': stage.name,
        'status': stage.status.name,
        'routeId': official?.id ?? stage.officialRouteId ?? stage.id,
        'start': stage.start,
        'end': stage.end,
        'transport': stage.transport.name,
        'waypoints': stage.waypoints.map((item) => item.toJson()).toList(growable: false),
        'distanceMeters': official?.distanceMeters ?? stage.distanceMeters,
        'durationSeconds': official?.durationSeconds ?? stage.durationSeconds,
        'routeProfile': stage.routeProfile,
        'routePreferences': stage.routePreferences.toJson(),
        'geometry': [for (final point in official?.geometry ?? const <GeoPoint>[]) [point.lon, point.lat]],
        'maneuvers': [
          for (final maneuver in official?.maneuvers ?? const <NavigationManeuver>[]) maneuver.toJson()
        ],
        'speedLimitSections': [
          for (final section in official?.speedLimitSections ?? const <RouteSpeedLimitSection>[]) section.toJson()
        ],
      };
    }).toList(growable: false),
  };

  Future<void> initialize() async {
    loading = true;
    appThemeMode = store.readString('app_theme_mode') ?? 'dark';
    if (!const {'system', 'light', 'dark'}.contains(appThemeMode)) appThemeMode = 'dark';
    androidAutoThemeMode = store.readString('android_auto_theme_mode') ?? 'system';
    if (!const {'system', 'light', 'dark'}.contains(androidAutoThemeMode)) androidAutoThemeMode = 'system';
    notifications = notificationRepository.load();
    _handlePlatformUserChange();
    navigationLanguage = store.readString('navigation_language') ?? 'auto';
    if (!const {'auto', 'nb', 'en'}.contains(navigationLanguage)) navigationLanguage = 'auto';
    notifyListeners();
    try {
      trips = _mergeLocalTripSnapshots(trips);
      final storedActiveId = store.readString('active_trip_id');
      activeTrip = trips.where((trip) => trip.id == storedActiveId && _canBeActiveTrip(trip)).firstOrNull;
      if (AppConfig.devSeed) _loadDevSeed();
      if (auth.signedIn) await refreshCloud();
      await _importAndroidAutoRecordings();
    } catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      notifyListeners();
      _scheduleAndroidAutoSync();
      _startPlatformNoticePolling();
      if (auth.signedIn) unawaited(refreshPlatformNotices());
    }
  }

  /// Drop user-specific global notices immediately when credentials change.
  void _handlePlatformUserChange() {
    final uid = auth.user?.id;
    if (uid == _platformNoticeUserId) return;
    _platformNoticeGeneration++;
    _platformNoticeUserId = uid;
    if (profile?.id != uid) {
      profile = null;
      profileLoading = false;
    }
    _platformNotices = const [];
    _platformNoticeStates = const {};
    platformNoticeError = null;
    notifications = notifications.where((n) => !PlatformNoticeMapper.isPlatformNotice(n)).toList(growable: false);
    if (!_isDisposed) notifyListeners();
    if (uid != null) unawaited(refreshPlatformNotices());
  }

  void _startPlatformNoticePolling() {
    _platformNoticePollTimer?.cancel();
    _platformNoticePollTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (auth.signedIn) unawaited(refreshPlatformNotices());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && auth.signedIn) {
      unawaited(refreshPlatformNotices());
    }
  }

  Future<void> refreshPlatformNotices() async {
    final uid = auth.user?.id;
    if (uid == null || _isDisposed) return;
    if (uid != _platformNoticeUserId) _handlePlatformUserChange();
    final generation = _platformNoticeGeneration;
    if (_platformRequestGeneration == generation) return;
    _platformRequestGeneration = generation;
    try {
      final rows = await auth.listPlatformOperationsNotices(limit: 50);
      final states = await auth.listOwnOperationsNoticeStates();
      if (_isDisposed || generation != _platformNoticeGeneration || auth.user?.id != uid) return;
      final parsed = rows.map(PlatformOperationsNotice.fromDatabase).whereType<PlatformOperationsNotice>()
          .where((notice) => notice.forMobile).toList(growable: false);
      final stateById = <String, Map<String, dynamic>>{
        for (final row in states)
          if (row['notice_id'] != null) row['notice_id'].toString(): row,
      };
      final history = parsed.where((notice) =>
          notice.enabled && notice.title.trim().isNotEmpty &&
          (notice.startsAt == null || !DateTime.now().isBefore(notice.startsAt!)) &&
          stateById[notice.id]?['dismissed_at'] == null).map((notice) =>
              PlatformNoticeMapper.toNotification(notice,
                readAt: DateTime.tryParse(stateById[notice.id]?['read_at']?.toString() ?? ''))).toList();
      _platformNotices = parsed;
      _platformNoticeStates = stateById;
      notifications = [
        ...history,
        ...notifications.where((item) => !PlatformNoticeMapper.isPlatformNotice(item)),
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      platformNoticeError = null;
      notifyListeners();
    } catch (_) {
      if (!_isDisposed && generation == _platformNoticeGeneration) {
        platformNoticeError = 'Kunne ikke synkronisere systemmeldinger fra Supabase.';
        notifyListeners();
      }
    } finally {
      if (_platformRequestGeneration == generation) _platformRequestGeneration = null;
    }
  }

  Future<bool> dismissPlatformNotice(String noticeId) async {
    final uid = auth.user?.id;
    if (uid == null || uid != _platformNoticeUserId) return false;
    final generation = _platformNoticeGeneration;
    try {
      final saved = await auth.saveOperationsNoticeState(noticeId, markRead: true, dismiss: true);
      if (_isDisposed || generation != _platformNoticeGeneration || auth.user?.id != uid) return false;
      _platformNoticeGeneration++; // Invalidate overlapping, stale poll responses.
      _platformNoticeStates = {..._platformNoticeStates, noticeId: saved};
      notifications = notifications.where((item) => item.id != 'system:$noticeId').toList(growable: false);
      platformNoticeError = null;
      notifyListeners();
      return true;
    } catch (_) {
      if (!_isDisposed && generation == _platformNoticeGeneration && auth.user?.id == uid) {
        platformNoticeError = 'Kunne ikke lagre skjult-status i Supabase.';
        notifyListeners();
      }
      return false;
    }
  }

  Future<void> addNotification(GoViaNotification notification) async {
    if (notification.id.isEmpty || notification.title.trim().isEmpty) return;
    notifications = [
      notification,
      ...notifications.where((item) => item.id != notification.id),
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await notificationRepository.save(notifications);
    notifyListeners();
  }

  Future<void> refreshCloudNotifications() async {
    final uid = auth.user?.id;
    if (uid == null || uid.isEmpty) return;
    try {
      final rows = await auth.listTripNotifications(limit: 250);
      for (final row in rows) {
        await _ingestCloudNotificationRow(row, notify: false);
      }
      await notificationRepository.save(notifications);
      await auth.subscribeTripNotifications((row) {
        unawaited(_ingestCloudNotificationRow(row));
      });
      notifyListeners();
    } catch (_) {
      // Notification sync is non-critical; trip hydration must remain available.
    }
  }

  Future<void> _ingestCloudNotificationRow(Map<String, dynamic> row, {bool notify = true}) async {
    final uid = auth.user?.id;
    if (uid == null || uid.isEmpty) return;
    final mapped = CloudNotificationMapper.fromTripNotificationRow(row, currentUserId: uid);
    if (mapped == null || _isCloudNotificationArchived(mapped.id)) return;
    final existing = notifications.where((item) => item.id == mapped.id).firstOrNull;
    final merged = existing?.isRead == true && !mapped.isRead ? mapped.copyWith(readAt: existing!.readAt) : mapped;
    notifications = [merged, ...notifications.where((item) => item.id != merged.id)]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await notificationRepository.save(notifications);
    if (notify) notifyListeners();
  }

  bool _isCloudNotificationArchived(String id) {
    final archived = store.readJson('notification_archived_cloud_v1');
    return archived?[id] == true;
  }

  Future<void> _rememberCloudNotificationArchived(String id) async {
    final archived = store.readJson('notification_archived_cloud_v1') ?? <String, dynamic>{};
    archived[id] = true;
    await store.writeJson('notification_archived_cloud_v1', archived);
  }

  Future<void> markNotificationRead(String id) async {
    final index = notifications.indexWhere((item) => item.id == id && !item.isRead);
    if (index < 0) return;
    final platformId = PlatformNoticeMapper.noticeId(notifications[index]);
    if (platformId != null) {
      final uid = auth.user?.id;
      if (uid == null || uid != _platformNoticeUserId) return;
      final generation = _platformNoticeGeneration;
      try {
        final saved = await auth.saveOperationsNoticeState(platformId, markRead: true, dismiss: false);
        if (_isDisposed || generation != _platformNoticeGeneration || auth.user?.id != uid) return;
        _platformNoticeGeneration++; // Ignore a poll started before this write.
        _platformNoticeStates = {..._platformNoticeStates, platformId: saved};
        platformNoticeError = null;
      } catch (_) {
        if (!_isDisposed && generation == _platformNoticeGeneration && auth.user?.id == uid) {
          platformNoticeError = 'Kunne ikke lagre lest-status i Supabase.';
          notifyListeners();
        }
        return;
      }
    }
    final updated = [...notifications];
    updated[index] = updated[index].copyWith(readAt: DateTime.now());
    notifications = List.unmodifiable(updated);
    final cloudId = updated[index].metadata['cloudId']?.toString();
    final readBy = updated[index].metadata['readBy'];
    if (cloudId != null && cloudId.isNotEmpty) {
      try {
        await auth.markTripNotificationRead(cloudId, readBy: readBy is List ? readBy.map((value) => value.toString()).toList(growable: false) : const []);
      } catch (_) {}
    }
    await notificationRepository.save(notifications);
    notifyListeners();
  }

  Future<void> markAllNotificationsRead() async {
    if (notifications.every((item) => item.isRead)) return;
    final ids = notifications.where((item) => !item.isRead).map((item) => item.id).toList(growable: false);
    for (final id in ids) {
      await markNotificationRead(id);
      // Stop if a remote system state could not be confirmed.
      if (notifications.any((item) => item.id == id && !item.isRead) &&
          platformNoticeError != null) {
        return;
      }
    }
  }

  Future<bool> archiveNotification(String id) async {
    final item = notifications.where((notification) => notification.id == id).firstOrNull;
    final next = notifications.where((notification) => notification.id != id).toList(growable: false);
    if (next.length == notifications.length) return false;
    final platformId = item == null ? null : PlatformNoticeMapper.noticeId(item);
    if (platformId != null) return dismissPlatformNotice(platformId);
    if (item?.metadata['source'] == 'trip_notifications') await _rememberCloudNotificationArchived(id);
    notifications = next;
    await notificationRepository.save(notifications);
    notifyListeners();
    return true;
  }

  Future<void> clearNotifications() async {
    if (notifications.isEmpty) return;
    final systemIds = notifications.map(PlatformNoticeMapper.noticeId).whereType<String>().toList(growable: false);
    for (final noticeId in systemIds) {
      if (!await dismissPlatformNotice(noticeId)) return;
    }
    for (final item in notifications.where((notification) => notification.metadata['source'] == 'trip_notifications')) {
      await _rememberCloudNotificationArchived(item.id);
    }
    notifications = const [];
    await notificationRepository.save(notifications);
    notifyListeners();
  }

  Trip? tripById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final trip in trips) {
      if (trip.id == id) return trip;
    }
    return null;
  }

  Stage? stageById(String? stageId, {String? tripId}) {
    if (stageId == null || stageId.isEmpty) return null;
    final candidates = tripId == null ? trips : trips.where((trip) => trip.id == tripId);
    for (final trip in candidates) {
      for (final stage in trip.stages) {
        if (stage.id == stageId) return stage;
      }
    }
    return null;
  }

  void setShellIndex(int index) {
    shellIndex = index;
    notifyListeners();
  }

  Future<void> refreshCloud() async {
    if (!auth.signedIn) return;
    final owner = auth.user?.id;
    bool current() => !_isDisposed && auth.user?.id == owner;
    try {
      await _flushPendingTripStatusUpdates();
      if (!current()) return;
      try { await refreshProfile(notify: false); } catch (_) {}
      if (!current()) return;
      final result = await api.domain('trip', 'listForUser', const []);
      if (!current()) return;
      final raw = _unwrapList(result);
      final cloudTrips = await Future.wait(raw.map((row) async {
        final base = _tripFromLooseJson(row);
        if (!current()) return base;
        try {
          final stageResult = await api.domain('stage', 'listForTrip', [base.id]);
          final stages = _unwrapList(stageResult).map(_stageFromLooseJson).toList(growable: false)
            ..sort((a, b) => a.day != b.day ? a.day.compareTo(b.day) : a.order.compareTo(b.order));
          return _copyTrip(base, stages: stages);
        } catch (_) {
          return base;
        }
      }));
      if (!current()) return;
      trips = _mergeLocalTripSnapshots(_mergeCompletedSnapshots(cloudTrips));
      final storedActiveId = store.readString('active_trip_id');
      activeTrip = trips.where((trip) => trip.id == storedActiveId && _canBeActiveTrip(trip)).firstOrNull
          ?? trips.where((trip) => trip.status == TripStatus.active).firstOrNull
          ?? trips.where((trip) => trip.status == TripStatus.planned).firstOrNull;
      offline = false;
      error = null;
      await refreshCloudNotifications();
      if (!current()) return;
      final weatherTrip = activeTrip;
      if (weatherTrip != null) unawaited(refreshTripWeather(weatherTrip));
      try {
        await refreshChat();
      } catch (_) {
        // Chat is independent of trip hydration.
      }
    } catch (_) {
      if (!current()) return;
      offline = true;
      trips = _mergeLocalTripSnapshots(_mergeCompletedSnapshots(trips));
      error = 'Cloud-sync utilgjengelig. Viser lokal data der den finnes.';
    }
    if (!current()) return;
    notifyListeners();
    _scheduleAndroidAutoSync();
  }


  Future<Trip> redeemDesktopHandoff(String rawCode) async {
    if (!auth.signedIn) {
      throw StateError('Du må være innlogget for å hente en tur fra Desktop.');
    }
    final code = rawCode.trim();
    if (code.isEmpty) {
      throw StateError('QR-koden er tom.');
    }
    String token = code;
    final uri = Uri.tryParse(code);
    if (uri != null && uri.scheme == 'govia' && uri.host == 'trip-handoff') {
      token = uri.queryParameters['token']?.trim() ?? '';
    }
    if (token.length < 20) {
      throw StateError('QR-koden er ikke en gyldig GoVia-turkode.');
    }

    final response = await api.domain('mobileHandoff', 'redeem', [token]);
    final payload = _unwrapScalar(response);
    if (payload is! Map) {
      throw StateError('GoVia returnerte ikke et gyldig handoff-svar.');
    }
    final data = Map<String, dynamic>.from(payload);
    final snapshotRaw = data['snapshot'];
    if (snapshotRaw is! Map) {
      throw StateError('Tur-snapshot mangler i svaret.');
    }
    final snapshot = Map<String, dynamic>.from(snapshotRaw);
    final tripRaw = snapshot['trip'];
    if (tripRaw is! Map) {
      throw StateError('Turen mangler i snapshotet.');
    }
    final base = _tripFromLooseJson(Map<String, dynamic>.from(tripRaw));
    final nestedTripStages = tripRaw['stages'];
    final stageSource = snapshot['stages'] is List ? snapshot['stages'] : nestedTripStages;
    final stageRows = (stageSource as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
    for (final row in stageRows) {
      final rowTripId = (row['trip_id'] ?? row['tripId'])?.toString();
      if (rowTripId != null && rowTripId.isNotEmpty && rowTripId != base.id) {
        throw StateError('Turintegritet brutt: snapshotet inneholder etappe fra en annen tur.');
      }
    }
    final stages = stageRows.map(_stageFromLooseJson).toList(growable: false)
      ..sort((a, b) => a.day != b.day ? a.day.compareTo(b.day) : a.order.compareTo(b.order));
    final imported = _copyTrip(base, stages: stages);
    trips = [imported, ...trips.where((trip) => trip.id != imported.id)];
    activeTrip = imported;
    chatConversationId = null;
    messages = const [];
    await store.writeString('active_trip_id', imported.id);
    offline = false;
    error = null;
    notifyListeners();
    _scheduleAndroidAutoSync();
    try { await refreshChat(); } catch (_) {}
    await addNotification(GoViaNotification(
      id: 'desktop-handoff-${imported.id}',
      type: GoViaNotificationType.trip,
      title: 'Tur hentet fra Desktop',
      body: '${imported.name} er tilgjengelig i GoVia.',
      createdAt: DateTime.now(),
      target: GoViaNotificationTarget(type: GoViaNotificationTargetType.trip, tripId: imported.id),
    ));
    return imported;
  }

  Future<void> refreshProfile({bool notify = true}) async {
    final user = auth.user;
    if (user == null) return;
    bool current() => !_isDisposed && auth.user?.id == user.id;
    final cacheKey = 'profile_cache_${user.id}';
    profileLoading = true;
    if (notify) notifyListeners();
    try {
      final result = await api.domain('profile', 'getById', [user.id]);
      if (!current()) return;
      final raw = _unwrapScalar(result);
      if (raw is Map && raw['id'] == user.id) {
        profile = _profileFromLooseJson(Map<String, dynamic>.from(raw), fallbackEmail: user.email ?? '');
        await store.writeJson(cacheKey, _profileToJson(profile!));
      } else {
        throw StateError('GoVia returnerte ikke den aktive brukerens profil.');
      }
    } catch (_) {
      if (!current()) return;
      final cached = store.readJson(cacheKey);
      if (cached != null && cached['id'] == user.id) {
        profile = _profileFromLooseJson(cached, fallbackEmail: user.email ?? '');
      }
      rethrow;
    } finally {
      if (current()) {
        profileLoading = false;
        if (notify) notifyListeners();
      }
    }
  }

  Future<void> updateProfile({
    String? displayName,
    String? bio,
    String? location,
    String? avatarUrl,
    StageTransport? preferredTransport,
    String? unitSystem,
    bool? voiceEnabled,
    String? locationSharing,
    bool? profilePublic,
    bool? showPublishedRoutes,
    bool? allowRouteRatings,
  }) async {
    final user = auth.user;
    if (user == null) throw StateError('Du må være innlogget.');
    final patch = <String, dynamic>{
      if (displayName != null) 'display_name': displayName.trim(),
      if (bio != null) 'bio': bio.trim(),
      if (location != null) 'location': location.trim(),
      if (avatarUrl != null) 'avatar_data': avatarUrl,
      if (preferredTransport != null) 'preferred_transport_mode': preferredTransport.name,
      if (unitSystem != null) 'unit_system': unitSystem,
      if (voiceEnabled != null) 'voice_enabled': voiceEnabled,
      if (locationSharing != null) 'location_sharing': locationSharing,
      if (profilePublic != null) 'profile_public': profilePublic,
      if (showPublishedRoutes != null) 'show_published_routes': showPublishedRoutes,
      if (allowRouteRatings != null) 'allow_route_ratings': allowRouteRatings,
    };
    if (patch.isEmpty) return;
    final result = await api.domain('profile', 'update', [user.id, patch]);
    final raw = _unwrapScalar(result);
    if (_isDisposed || auth.user?.id != user.id) return;
    if (raw is! Map || raw['id'] != user.id) throw StateError('GoVia bekreftet ikke profiloppdateringen.');
    profile = _profileFromLooseJson(Map<String, dynamic>.from(raw), fallbackEmail: user.email ?? '');
    await store.writeJson('profile_cache_${user.id}', _profileToJson(profile!));
    if (_isDisposed || auth.user?.id != user.id) return;
    notifyListeners();
    if (voiceEnabled != null) _scheduleAndroidAutoSync();
  }

  Future<void> uploadProfileAvatar({
    required Uint8List bytes,
    required String extension,
    required String contentType,
  }) async {
    final url = await auth.uploadProfileAvatar(bytes: bytes, extension: extension, contentType: contentType);
    await updateProfile(avatarUrl: url);
  }


  Future<void> refreshPublishedRoutes({StageTransport? transport}) async {
    if (!auth.signedIn) return;
    try {
      final result = await api.domain('publishedRoute', 'listPublished', [transport?.name]);
      final raw = _unwrapList(result);
      publishedRoutes = raw.map(_publishedRouteFromLooseJson).toList(growable: false);
      notifyListeners();
    } catch (_) {
      // Community backend can be deployed independently from the mobile client.
      // Never replace the rest of the app state with an error just because Discover is unavailable.
    }
  }

  Future<PublishedRoute> publishStage({
    required Stage stage,
    required String title,
    required String description,
    List<String> tags = const [],
    String visibility = 'public',
    String status = 'published',
    String? sourceTripId,
  }) async {
    if (!auth.signedIn) throw StateError('Du må være innlogget for å publisere.');
    RouteCandidate? official;
    for (final candidate in stage.routeCandidates) {
      if (candidate.id == stage.officialRouteId || (official == null && candidate.official)) official = candidate;
    }
    if (official == null && stage.transport != StageTransport.ferry) {
      throw StateError('Etappen mangler en offisiell rute.');
    }
    final payload = <String, dynamic>{
      'title': title.trim(),
      'description': description.trim(),
      'transport_mode': stage.transport.name,
      'start_label': stage.start,
      'end_label': stage.end,
      'distance_m': stage.distanceMeters,
      'duration_s': stage.durationSeconds,
      'geometry': [
        for (final point in official?.geometry ?? const <GeoPoint>[])
          [point.lon, point.lat],
      ],
      'tags': tags,
      'source_trip_id': sourceTripId,
      'source_stage_id': stage.id,
      'visibility': visibility,
      'status': status,
    };
    final result = await api.domain('publishedRoute', 'create', [payload]);
    final raw = result['data'] ?? result['result'];
    if (raw is! Map) throw StateError('Ugyldig svar ved publisering.');
    final route = _publishedRouteFromLooseJson(Map<String, dynamic>.from(raw));
    publishedRoutes = [route, ...publishedRoutes.where((item) => item.id != route.id)];
    myPublishedRoutes = [route, ...myPublishedRoutes.where((item) => item.id != route.id)];
    notifyListeners();
    return route;
  }

  Future<void> refreshMyPublishedRoutes() async {
    if (!auth.signedIn) return;
    final result = await api.domain('publishedRoute', 'listMine', const []);
    myPublishedRoutes = _unwrapList(result).map(_publishedRouteFromLooseJson).toList(growable: false);
    notifyListeners();
  }

  Future<PublishedRoute> updatePublishedRoute({
    required PublishedRoute route,
    required String title,
    required String description,
    required List<String> tags,
    required String visibility,
    String? status,
  }) async {
    final payload = <String, dynamic>{
      'title': title.trim(),
      'description': description.trim(),
      'transport_mode': route.transport.name,
      'start_label': route.start,
      'end_label': route.end,
      'distance_m': route.distanceMeters,
      'duration_s': route.durationSeconds,
      'geometry': [for (final point in route.geometry) [point.lon, point.lat]],
      'tags': tags,
      'source_trip_id': route.sourceTripId,
      'source_stage_id': route.sourceStageId,
      'visibility': visibility,
      'status': status ?? route.status,
    };
    final result = await api.domain('publishedRoute', 'update', [route.id, payload]);
    final raw = _unwrapScalar(result);
    if (raw is! Map) throw StateError('Ugyldig svar ved oppdatering.');
    final updated = _publishedRouteFromLooseJson(Map<String, dynamic>.from(raw));
    publishedRoutes = [for (final item in publishedRoutes) if (item.id == updated.id) updated else item];
    myPublishedRoutes = [for (final item in myPublishedRoutes) if (item.id == updated.id) updated else item, if (!myPublishedRoutes.any((item) => item.id == updated.id)) updated];
    notifyListeners();
    return updated;
  }

  Future<void> archivePublishedRoute(PublishedRoute route) async {
    await api.domain('publishedRoute', 'archive', [route.id]);
    await refreshMyPublishedRoutes();
    await refreshPublishedRoutes();
  }

  Future<void> deletePublishedRoute(PublishedRoute route) async {
    await api.domain('publishedRoute', 'delete', [route.id]);
    myPublishedRoutes = myPublishedRoutes.where((item) => item.id != route.id).toList(growable: false);
    publishedRoutes = publishedRoutes.where((item) => item.id != route.id).toList(growable: false);
    notifyListeners();
  }

  Future<void> setPublishedRouteCover(PublishedRoute route, PublishedRoutePhoto photo) async {
    await api.domain('publishedRoute', 'setCoverPhoto', [route.id, photo.id]);
    await refreshMyPublishedRoutes();
    await refreshPublishedRouteDetail(route.id);
  }

  Future<void> removePublishedRoutePhoto(PublishedRoute route, PublishedRoutePhoto photo) async {
    await api.domain('publishedRoute', 'removePhoto', [photo.id]);
    await refreshMyPublishedRoutes();
    await refreshPublishedRouteDetail(route.id);
  }

  Future<void> setPublishedRouteFavorite(PublishedRoute route, bool saved) async {
    if (!auth.signedIn) throw StateError('Du må være innlogget.');
    await api.domain('publishedRoute', saved ? 'addFavorite' : 'removeFavorite', [route.id]);
    publishedRoutes = [
      for (final item in publishedRoutes)
        if (item.id == route.id)
          PublishedRoute(
            id: item.id,
            title: item.title,
            authorName: item.authorName,
            transport: item.transport,
            start: item.start,
            end: item.end,
            distanceMeters: item.distanceMeters,
            durationSeconds: item.durationSeconds,
            description: item.description,
            geometry: item.geometry,
            tags: item.tags,
            photos: item.photos,
            saved: saved,
            ratingCount: item.ratingCount,
            rating: item.rating,
            myRating: item.myRating,
            allowRatings: item.allowRatings,
            authorId: item.authorId,
            visibility: item.visibility,
            status: item.status,
            sourceTripId: item.sourceTripId,
            sourceStageId: item.sourceStageId,
          )
        else
          item,
    ];
    notifyListeners();
  }


  Future<PublishedRoute> refreshPublishedRouteDetail(String routeId) async {
    final result = await api.domain('publishedRoute', 'getById', [routeId]);
    final raw = _unwrapScalar(result);
    if (raw is! Map) throw StateError('Fant ikke den publiserte ruten.');
    final route = _publishedRouteFromLooseJson(Map<String, dynamic>.from(raw));
    publishedRoutes = [
      for (final item in publishedRoutes) if (item.id == route.id) route else item,
      if (!publishedRoutes.any((item) => item.id == route.id)) route,
    ];
    notifyListeners();
    return route;
  }

  Future<PublishedRoute> setPublishedRouteRating(
    PublishedRoute route, {
    required int experience,
    required int scenery,
    required int surface,
  }) async {
    await api.domain('publishedRoute', 'setRating', [route.id, {
      'experience': experience,
      'scenery': scenery,
      'surface': surface,
    }]);
    return refreshPublishedRouteDetail(route.id);
  }

  Future<ElevationProfile> loadElevationProfile(PublishedRoute route) async {
    if (route.geometry.length < 2) throw StateError('Ruten mangler geometri for høydeprofil.');
    final result = await api.postJson('/api/v1/map/elevation-profile', {
      'geometry': [for (final point in route.geometry) [point.lon, point.lat]],
    });
    final raw = _unwrapScalar(result);
    if (raw is! Map) throw StateError('Kunne ikke hente høydeprofil.');
    final json = Map<String, dynamic>.from(raw);
    final samples = (json['samples'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => ElevationSample(
              distanceMeters: (item['distanceMeters'] as num? ?? 0).round(),
              elevationMeters: (item['elevationMeters'] as num? ?? 0).round(),
            ))
        .toList(growable: false);
    if (samples.length < 2) throw StateError('Høydeprofilen mangler datapunkter.');
    return ElevationProfile(
      samples: samples,
      ascentMeters: (json['ascentMeters'] as num? ?? 0).round(),
      descentMeters: (json['descentMeters'] as num? ?? 0).round(),
      minElevationMeters: (json['minElevationMeters'] as num? ?? 0).round(),
      maxElevationMeters: (json['maxElevationMeters'] as num? ?? 0).round(),
      source: json['source']?.toString() ?? '',
    );
  }

  Future<void> refreshMapWeather(GeoPoint point, {String label = 'Kartområdet', bool force = false}) async {
    if (!point.lat.isFinite || !point.lon.isFinite || point.lat.abs() > 90 || point.lon.abs() > 180) return;
    if (!force && mapWeatherLoading && _mapWeatherRequestPoint != null && _distanceMeters(_mapWeatherRequestPoint!, point) < 1000) return;
    final now = DateTime.now();
    final cachedDate = mapWeather?.date;
    final sameDay = cachedDate != null && cachedDate.year == now.year && cachedDate.month == now.month && cachedDate.day == now.day;
    if (!force && sameDay && _mapWeatherPoint != null && _mapWeatherFetchedAt != null &&
        now.difference(_mapWeatherFetchedAt!) < const Duration(minutes: 30) &&
        _distanceMeters(_mapWeatherPoint!, point) < 1000) {
      mapWeatherLocation = label;
      notifyListeners();
      return;
    }
    final generation = ++_mapWeatherGeneration;
    _mapWeatherRequestPoint = point;
    mapWeather = null;
    mapWeatherLoading = true;
    mapWeatherMessage = null;
    mapWeatherLocation = label;
    notifyListeners();
    try {
      // The existing API requires two endpoints and permits coincident points.
      // Reuse its daily forecast for one location; this is not a current observation.
      final coordinate = <double>[point.lon, point.lat];
      final response = await api.postJson('/api/v1/weather/route', {
        'days': 2,
        'points': [coordinate, coordinate],
      }).timeout(const Duration(seconds: 25));
      if (generation != _mapWeatherGeneration) return;
      final parsed = TripWeatherParser.parseForDate(response, now);
      if (parsed == null || (parsed.points.first.tempMin == null && parsed.points.first.tempMax == null)) {
        mapWeatherMessage = 'Ingen dagsprognose tilgjengelig for kartområdet.';
      } else {
        mapWeather = parsed;
        _mapWeatherPoint = point;
        _mapWeatherFetchedAt = now;
      }
    } on ApiException catch (e) {
      if (generation != _mapWeatherGeneration) return;
      mapWeatherMessage = switch (e.code) {
        'capability_required' => 'Værtjenesten må være aktiv for kontoen din.',
        'weather_provider_not_configured' => 'Værleverandøren må konfigureres i GoVia Admin.',
        'missing_session' => 'Logg inn på nytt for å hente vær.',
        _ => 'Kunne ikke hente vær: ${e.message}',
      };
    } catch (_) {
      if (generation != _mapWeatherGeneration) return;
      mapWeatherMessage = 'Kunne ikke hente vær. Kontroller forbindelsen og prøv igjen.';
    } finally {
      if (generation == _mapWeatherGeneration) {
        mapWeatherLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> refreshTripWeather([Trip? requestedTrip]) async {
    final trip = requestedTrip ?? activeTrip;
    if (trip == null) {
      weather = const [];
      weatherMessage = 'Velg en tur for å se vær langs ruten.';
      weatherTripId = null;
      notifyListeners();
      return;
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tripStart = DateTime(trip.startDate.year, trip.startDate.month, trip.startDate.day);
    final tripEnd = DateTime(trip.endDate.year, trip.endDate.month, trip.endDate.day);
    final targetDate = !today.isBefore(tripStart) && !today.isAfter(tripEnd) ? today : tripStart;
    weatherTripId = trip.id;
    weatherForecastDate = targetDate;
    weatherProviderLabel = null;
    weatherGeneratedAt = null;

    if (!TripWeatherParser.withinForecastWindow(targetDate, now)) {
      weather = const [];
      weatherLoading = false;
      weatherMessage = targetDate.isAfter(today)
          ? 'Værprognose er ikke tilgjengelig ennå. GoVia henter vær automatisk når turen er innenfor 9-dagersvinduet.'
          : 'Værprognosen for denne turdatoen er ikke lenger tilgjengelig.';
      notifyListeners();
      return;
    }

    final points = _weatherRouteCoordinates(trip);
    if (points.length < 2) {
      weather = const [];
      weatherLoading = false;
      weatherMessage = 'Turen mangler beregnet rutegeometri. Beregn ruten før vær langs turen kan hentes.';
      notifyListeners();
      return;
    }

    weatherLoading = true;
    weatherMessage = null;
    notifyListeners();
    try {
      final response = await api.postJson('/api/v1/weather/route', {
        'tripId': trip.id,
        'days': TripWeatherParser.daysToRequest(targetDate, now),
        'points': points,
      });
      final parsed = TripWeatherParser.parseForDate(response, targetDate);
      if (parsed == null) {
        weather = const [];
        weatherMessage = 'Ingen værprognose er tilgjengelig for turdatoen ennå.';
      } else {
        weather = parsed.points;
        weatherProviderLabel = parsed.providerLabel.isNotEmpty ? parsed.providerLabel : parsed.provider;
        weatherGeneratedAt = parsed.generatedAt;
        weatherMessage = null;
        await _createMaterialWeatherAlerts(trip, parsed);
      }
    } on ApiException catch (e) {
      weather = const [];
      weatherMessage = e.code == 'capability_required'
          ? 'Vær langs ruten krever at Vær-tjenesten er aktiv for kontoen.'
          : 'Kunne ikke hente vær akkurat nå: ${e.message}';
    } catch (_) {
      weather = const [];
      weatherMessage = 'Kunne ikke hente vær akkurat nå.';
    } finally {
      weatherLoading = false;
      notifyListeners();
    }
  }

  List<List<double>> _weatherRouteCoordinates(Trip trip) {
    final geometry = <GeoPoint>[];
    for (final stage in [...trip.stages]..sort((a, b) => a.day != b.day ? a.day.compareTo(b.day) : a.order.compareTo(b.order))) {
      final official = stage.routeCandidates.where((route) => route.id == stage.officialRouteId).firstOrNull
          ?? stage.routeCandidates.where((route) => route.official).firstOrNull
          ?? stage.routeCandidates.firstOrNull;
      for (final point in official?.geometry ?? const <GeoPoint>[]) {
        if (geometry.isEmpty || geometry.last.lon != point.lon || geometry.last.lat != point.lat) geometry.add(point);
      }
    }
    if (geometry.length <= 20) return [for (final point in geometry) [point.lon, point.lat]];
    return [
      for (var i = 0; i < 20; i++)
        [
          geometry[((geometry.length - 1) * i / 19).round()].lon,
          geometry[((geometry.length - 1) * i / 19).round()].lat,
        ],
    ];
  }

  Future<void> _createMaterialWeatherAlerts(Trip trip, TripWeatherDay forecast) async {
    if (forecast.points.isEmpty) return;
    final date = '${forecast.date.year.toString().padLeft(4, '0')}-${forecast.date.month.toString().padLeft(2, '0')}-${forecast.date.day.toString().padLeft(2, '0')}';
    final maxWind = forecast.points.map((point) => point.wind).fold<double>(0, (value, next) => math.max(value, next).toDouble());
    final maxPrecip = forecast.points.map((point) => point.precipitation).fold<double>(0, (value, next) => math.max(value, next).toDouble());
    final freezingWet = forecast.points.any((point) => (point.tempMin ?? point.temperature) <= 1 && point.precipitation > 0.1);
    final snow = forecast.points.any((point) => point.symbolCode.toLowerCase().contains('snow'));
    final thunder = forecast.points.any((point) => point.symbolCode.toLowerCase().contains('thunder'));

    Future<void> alert(String kind, String title, String body) => addNotification(GoViaNotification(
          id: 'weather-alert-${trip.id}-$date-$kind',
          type: GoViaNotificationType.weather,
          title: title,
          body: body,
          createdAt: forecast.generatedAt ?? DateTime.now(),
          priority: GoViaNotificationPriority.important,
          target: GoViaNotificationTarget(type: GoViaNotificationTargetType.weather, tripId: trip.id),
          metadata: {'source': 'route_weather', 'tripId': trip.id, 'forecastDate': date, 'kind': kind},
        ));

    if (maxWind >= 15) await alert('wind', 'Sterk vind på turen', 'Det er meldt vind opp mot ${maxWind.round()} m/s langs ${trip.name}.');
    if (maxPrecip >= 10) await alert('rain', 'Mye nedbør på turen', 'Det er meldt betydelig nedbør langs ${trip.name}.');
    if (freezingWet || snow) await alert('winter', 'Fare for vinterføre', 'Temperatur og nedbør kan gi glatt eller snødekt vei langs ${trip.name}.');
    if (thunder) await alert('thunder', 'Tordenvær langs turen', 'Det er meldt tordenvær langs ${trip.name}.');
  }

  Future<void> selectTrip(Trip trip) async {
    activeTrip = trip;
    chatConversationId = null;
    messages = const [];
    await store.writeString('active_trip_id', trip.id);
    notifyListeners();
    _scheduleAndroidAutoSync();
    if (auth.signedIn) {
      try { await refreshChat(); } catch (_) {}
      unawaited(refreshTripWeather(trip));
    }
  }

  Future<void> startNavigationStage(Stage stage, {RouteCandidate? navigationRoute}) async {
    Trip? trip;
    final current = activeTrip;
    if (current != null && current.stages.any((item) => item.id == stage.id)) {
      trip = current;
    } else {
      for (final candidate in trips) {
        if (candidate.stages.any((item) => item.id == stage.id)) {
          trip = candidate;
          break;
        }
      }
    }
    if (trip == null) return;

    final updatedStages = [
      for (final item in trip.stages)
        if (item.id == stage.id)
          _stageWithNavigationRoute(item, navigationRoute).copyWith(status: StageStatus.active)
        else if (item.status == StageStatus.active)
          item.copyWith(status: StageStatus.planned)
        else
          item,
    ];
    final active = _copyTrip(trip, status: TripStatus.active, stages: updatedStages);
    trips = [active, ...trips.where((item) => item.id != active.id)];
    activeTrip = active;
    await store.writeString('active_trip_id', active.id);
    await store.writeString('active_stage_id_${active.id}', stage.id);
    await _persistLocalTripSnapshot(active);

    if (auth.signedIn && active.ownerId.isNotEmpty && active.ownerId == auth.user?.id) {
      final pending = store.readJson('pending_trip_status_updates') ?? <String, dynamic>{};
      pending[active.id] = {
        'status': 'Aktiv',
        'startedAt': DateTime.now().toIso8601String(),
      };
      await store.writeJson('pending_trip_status_updates', pending);
      try { await _flushPendingTripStatusUpdates(); } catch (_) {}
    }
    notifyListeners();
    _scheduleAndroidAutoSync();
  }

  Stage _stageWithNavigationRoute(Stage stage, RouteCandidate? route, {List<StageWaypoint>? waypoints}) {
    if (route == null) return stage;
    final routes = <RouteCandidate>[
      route.copyWith(official: true),
      ...stage.routeCandidates.where((candidate) => candidate.id != route.id).map((candidate) => candidate.copyWith(official: false)),
    ];
    return stage.copyWith(
      distanceMeters: route.distanceMeters,
      durationSeconds: route.durationSeconds,
      routeCandidates: routes,
      officialRouteId: route.id,
      waypoints: waypoints ?? stage.waypoints,
    );
  }

  Future<void> updateNavigationStageRoute(String stageId, RouteCandidate route, {List<StageWaypoint>? waypoints}) async {
    Trip? owner;
    for (final candidate in trips) {
      if (candidate.stages.any((stage) => stage.id == stageId)) {
        owner = candidate;
        break;
      }
    }
    if (owner == null) return;
    final updated = _copyTrip(
      owner,
      stages: [
        for (final stage in owner.stages)
          if (stage.id == stageId) _stageWithNavigationRoute(stage, route, waypoints: waypoints) else stage,
      ],
    );
    trips = [updated, ...trips.where((trip) => trip.id != updated.id)];
    if (activeTrip?.id == updated.id) activeTrip = updated;
    await _persistLocalTripSnapshot(updated);
    await addNotification(GoViaNotification(
      id: 'route-updated-$stageId-${route.id}',
      type: GoViaNotificationType.navigation,
      title: 'Ruten er oppdatert',
      body: 'Etappen ${updated.stages.firstWhere((item) => item.id == stageId).start} → ${updated.stages.firstWhere((item) => item.id == stageId).end} bruker nå ${route.name}.',
      createdAt: DateTime.now(),
      target: GoViaNotificationTarget(type: GoViaNotificationTargetType.stage, tripId: updated.id, stageId: stageId),
    ));
    notifyListeners();
    _scheduleAndroidAutoSync();
  }

  String? activeStageIdForTrip(String tripId) => store.readString('active_stage_id_$tripId');

  static const _legacyPhoneNavigationRuntimeKey = 'phone_navigation_runtime_v2';

  /// Removes pre-Ferrostar Dart runtime snapshots left by older builds.
  Future<void> clearPhoneNavigationRuntime() => store.remove(_legacyPhoneNavigationRuntimeKey);


  Stage? nextStageAfter(Trip trip, Stage stage) {
    final ordered = [...trip.stages]..sort((a, b) {
      final day = a.day.compareTo(b.day);
      return day != 0 ? day : a.order.compareTo(b.order);
    });
    final index = ordered.indexWhere((item) => item.id == stage.id);
    if (index < 0) return null;
    for (var i = index + 1; i < ordered.length; i++) {
      if (ordered[i].status != StageStatus.completed) return ordered[i];
    }
    return null;
  }

  Future<void> deleteOwnTrip(Trip trip) async {
    final user = auth.user;
    if (user == null) {
      throw StateError('Du må være innlogget for å slette en tur.');
    }
    if (trip.ownerId.isNotEmpty && trip.ownerId != user.id) {
      throw StateError('Bare tureier kan slette denne turen.');
    }
    if (trip.ownerId.isNotEmpty) {
      await api.domain('trip', 'delete', [
        {'id': trip.id, 'ownerId': user.id},
      ]);
    }

    trips = trips.where((item) => item.id != trip.id).toList(growable: false);
    if (activeTrip?.id == trip.id) {
      activeTrip = null;
      chatConversationId = null;
      messages = const [];
      await store.remove('active_trip_id');
      await store.remove('active_stage_id_${trip.id}');
    }

    final completedIds = store.readJson('completed_trip_ids') ?? <String, dynamic>{};
    if (completedIds.remove(trip.id) != null) {
      await store.writeJson('completed_trip_ids', completedIds);
    }
    final snapshots = store.readJson('completed_trip_snapshots') ?? <String, dynamic>{};
    if (snapshots.remove(trip.id) != null) {
      await store.writeJson('completed_trip_snapshots', snapshots);
    }
    final pending = store.readJson('pending_trip_status_updates') ?? <String, dynamic>{};
    if (pending.remove(trip.id) != null) {
      await store.writeJson('pending_trip_status_updates', pending);
    }
    await _removeLocalTripSnapshot(trip.id);
    notifyListeners();
    _scheduleAndroidAutoSync();
  }

  Future<void> addLocalTrip(Trip trip) async {
    trips = [trip, ...trips.where((t) => t.id != trip.id)];
    activeTrip = trip;
    await _persistLocalTripSnapshot(trip);
    await store.writeString('active_trip_id', trip.id);
    notifyListeners();
    _scheduleAndroidAutoSync();
    if (auth.signedIn) unawaited(refreshTripWeather(trip));
  }

  Future<bool> completeNavigationStage(Stage stage) async {
    final trip = activeTrip;
    if (trip == null) return false;
    final updatedStages = [
      for (final item in trip.stages)
        if (item.id == stage.id) item.copyWith(status: StageStatus.completed) else item,
    ];

    final allStagesCompleted = updatedStages.isNotEmpty && updatedStages.every((item) => item.status == StageStatus.completed);
    if (!allStagesCompleted) {
      final updated = _copyTrip(trip, status: TripStatus.active, stages: updatedStages);
      trips = [updated, ...trips.where((item) => item.id != trip.id)];
      activeTrip = updated;
      await store.remove('active_stage_id_${trip.id}');
      await _persistLocalTripSnapshot(updated);
      await addNotification(GoViaNotification(
        id: 'stage-completed-${trip.id}-${stage.id}',
        type: GoViaNotificationType.trip,
        title: 'Etappe fullført',
        body: '${stage.start} → ${stage.end} er markert som fullført.',
        createdAt: DateTime.now(),
        target: GoViaNotificationTarget(type: GoViaNotificationTargetType.trip, tripId: trip.id),
      ));
      notifyListeners();
      _scheduleAndroidAutoSync();
      return false;
    }

    final completedAt = DateTime.now();
    final completed = _copyTrip(trip, status: TripStatus.completed, endDate: completedAt, stages: updatedStages);
    trips = [completed, ...trips.where((item) => item.id != trip.id)];
    activeTrip = null;
    await _persistLocalTripSnapshot(completed);
    await store.remove('active_trip_id');
    await store.remove('active_stage_id_${trip.id}');
    final completedIds = store.readJson('completed_trip_ids') ?? <String, dynamic>{};
    completedIds[trip.id] = completedAt.toIso8601String();
    await store.writeJson('completed_trip_ids', completedIds);
    final snapshots = store.readJson('completed_trip_snapshots') ?? <String, dynamic>{};
    snapshots[trip.id] = _tripToSnapshot(completed);
    await store.writeJson('completed_trip_snapshots', snapshots);
    if (auth.signedIn) {
      final pending = store.readJson('pending_trip_status_updates') ?? <String, dynamic>{};
      pending[trip.id] = {'status': 'Fullført', 'completedAt': completedAt.toIso8601String()};
      await store.writeJson('pending_trip_status_updates', pending);
      try { await _flushPendingTripStatusUpdates(); } catch (_) {}
    }
    await addNotification(GoViaNotification(
      id: 'trip-completed-${trip.id}',
      type: GoViaNotificationType.trip,
      title: 'Tur fullført',
      body: '${trip.name} er fullført og lagret i historikken.',
      createdAt: completedAt,
      priority: GoViaNotificationPriority.important,
      target: GoViaNotificationTarget(type: GoViaNotificationTargetType.trip, tripId: trip.id),
    ));
    notifyListeners();
    _scheduleAndroidAutoSync();
    return true;
  }


  Future<void> clonePublishedRoute(PublishedRoute route) async {
    final now = DateTime.now();
    final stage = Stage(
      id: 'community-${route.id}-${now.microsecondsSinceEpoch}',
      day: 0,
      order: 0,
      start: route.start,
      end: route.end,
      transport: route.transport,
      distanceMeters: route.distanceMeters,
      durationSeconds: route.durationSeconds,
      routeCandidates: [
        RouteCandidate(
          id: 'community-route-${route.id}',
          name: 'Publisert rute',
          distanceMeters: route.distanceMeters,
          durationSeconds: route.durationSeconds,
          geometry: route.geometry,
          official: true,
        ),
      ],
      officialRouteId: 'community-route-${route.id}',
    );
    final trip = Trip(
      id: 'community-trip-${route.id}-${now.microsecondsSinceEpoch}',
      name: route.title,
      startDate: now,
      endDate: now,
      start: route.start,
      end: route.end,
      status: TripStatus.planned,
      stages: [stage],
    );
    await addLocalTrip(trip);
  }

  Future<void> refreshChat() async {
    final trip = activeTrip;
    final user = auth.user;
    if (trip == null || user == null) {
      chatConversationId = null;
      messages = const [];
      notifyListeners();
      return;
    }
    chatLoading = true;
    notifyListeners();
    try {
      var conversationId = chatConversationId;
      if (conversationId == null || conversationId.isEmpty) {
        final ensured = await api.domain('chat', 'ensureTrip', [trip.id]);
        conversationId = _unwrapScalar(ensured)?.toString();
        if (conversationId == null || conversationId.isEmpty) throw StateError('Kunne ikke åpne tur-chat.');
        chatConversationId = conversationId;
      }
      final results = await Future.wait([
        api.domain('chat', 'listMessages', [
          {'conversationId': conversationId, 'tripId': trip.id, 'pageSize': 500}
        ]),
        api.domain('chat', 'listReactions', [
          {'conversationId': conversationId, 'tripId': trip.id}
        ]),
      ]);
      final rawMessages = _unwrapList(results[0]);
      final reactions = _unwrapList(results[1]);
      final reactionMap = <String, List<Map<String, dynamic>>>{};
      for (final reaction in reactions) {
        final messageId = (reaction['messageId'] ?? reaction['message_id'])?.toString() ?? '';
        if (messageId.isEmpty) continue;
        reactionMap.putIfAbsent(messageId, () => []).add(reaction);
      }
      messages = rawMessages.map((raw) {
        final id = raw['id']?.toString() ?? '';
        final senderId = (raw['senderId'] ?? raw['sender_id'])?.toString() ?? '';
        final mine = senderId == user.id;
        final participant = trip.participants.where((p) => p.id == senderId).firstOrNull;
        final messageReactions = reactionMap[id] ?? const [];
        final likes = messageReactions.where((item) => (item['reaction']?.toString() ?? 'like') == 'like').toList(growable: false);
        final createdAt = DateTime.tryParse((raw['createdAt'] ?? raw['created_at'])?.toString() ?? '') ?? DateTime.now();
        final editedAt = DateTime.tryParse((raw['editedAt'] ?? raw['edited_at'])?.toString() ?? '');
        final deletedAt = DateTime.tryParse((raw['deletedAt'] ?? raw['deleted_at'])?.toString() ?? '');
        return ChatMessage(
          id: id,
          sender: mine ? 'Du' : (participant?.name ?? 'Deltaker'),
          senderId: senderId,
          text: (raw['body'] ?? raw['text'])?.toString() ?? '',
          sentAt: createdAt,
          mine: mine,
          editedAt: editedAt,
          deletedAt: deletedAt,
          likeCount: likes.length,
          likedByMe: likes.any((item) => (item['userId'] ?? item['user_id'])?.toString() == user.id),
        );
      }).toList(growable: false);
    } finally {
      chatLoading = false;
      notifyListeners();
    }
  }

  Future<void> addMessage(String text) async {
    final clean = text.trim();
    final trip = activeTrip;
    final user = auth.user;
    if (clean.isEmpty || trip == null || user == null) return;
    if (chatConversationId == null) await refreshChat();
    final conversationId = chatConversationId;
    if (conversationId == null) throw StateError('Tur-chat er ikke tilgjengelig.');
    await api.domain('chat', 'createMessage', [
      {
        'id': 'mobile-${DateTime.now().microsecondsSinceEpoch}',
        'conversationId': conversationId,
        'tripId': trip.id,
        'senderId': user.id,
        'body': clean,
      }
    ]);
    await refreshChat();
  }

  Future<void> editMessage(ChatMessage message, String text) async {
    if (!message.mine || message.deleted) return;
    final clean = text.trim();
    if (clean.isEmpty) throw StateError('Meldingen kan ikke være tom.');
    await api.domain('chat', 'editMessage', [
      {'id': message.id, 'body': clean}
    ]);
    await refreshChat();
  }

  Future<void> deleteMessage(ChatMessage message) async {
    if (!message.mine || message.deleted) return;
    await api.domain('chat', 'deleteMessage', [
      {'id': message.id}
    ]);
    await refreshChat();
  }

  Future<void> toggleMessageLike(ChatMessage message) async {
    final user = auth.user;
    final trip = activeTrip;
    final conversationId = chatConversationId;
    if (user == null || trip == null || conversationId == null || message.deleted) return;
    if (message.likedByMe) {
      await api.domain('chat', 'removeReaction', [
        {'messageId': message.id, 'userId': user.id, 'reaction': 'like'}
      ]);
    } else {
      await api.domain('chat', 'addReaction', [
        {
          'messageId': message.id,
          'conversationId': conversationId,
          'tripId': trip.id,
          'userId': user.id,
          'reaction': 'like',
        }
      ]);
    }
    await refreshChat();
  }

  Future<PublishedRoutePhoto> uploadPublishedRoutePhoto({
    required PublishedRoute route,
    required Uint8List bytes,
    required String extension,
    required String contentType,
    String caption = '',
    double? lat,
    double? lon,
    int position = 0,
  }) async {
    final storagePath = await auth.uploadPublishedRoutePhoto(
      routeId: route.id,
      bytes: bytes,
      extension: extension,
      contentType: contentType,
    );
    try {
      final result = await api.domain('publishedRoute', 'addPhoto', [
        {
          'routeId': route.id,
          'storagePath': storagePath,
          'caption': caption.trim(),
          'lat': lat,
          'lon': lon,
          'position': position,
        }
      ]);
      final raw = _unwrapScalar(result);
      if (raw is! Map) throw StateError('Ugyldig svar ved bildeopplasting.');
      final photo = _publishedRoutePhotoFromLooseJson(Map<String, dynamic>.from(raw));
      await refreshPublishedRoutes();
      return photo;
    } catch (_) {
      try { await auth.removePublishedRoutePhoto(storagePath); } catch (_) {}
      rethrow;
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _mapWeatherGeneration++;
    _platformNoticeGeneration++;
    _platformNoticePollTimer?.cancel();
    unawaited(_authSubscription?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    unawaited(auth.stopTripNotificationRealtime());
    super.dispose();
  }

  void _loadDevSeed() {
    final now = DateTime.now();
    final stages = [
      Stage(
        id: 'stage-0', day: 0, order: 0, start: 'Bergen', end: 'Kristiansand', transport: StageTransport.motorcycle,
        distanceMeters: 462000, durationSeconds: 7 * 3600 + 15 * 60,
        routeCandidates: const [
          RouteCandidate(id: 'r0a', name: 'Anbefalt', distanceMeters: 462000, durationSeconds: 26100, official: true, geometry: [GeoPoint(lat:60.3913,lon:5.3221),GeoPoint(lat:60.10,lon:6.10),GeoPoint(lat:59.65,lon:6.35),GeoPoint(lat:59.00,lon:5.75),GeoPoint(lat:58.45,lon:6.00),GeoPoint(lat:58.1467,lon:7.9956)]),
          RouteCandidate(id: 'r0b', name: 'Svingete', distanceMeters: 489000, durationSeconds: 28200),
          RouteCandidate(id: 'r0c', name: 'Alternativ', distanceMeters: 475000, durationSeconds: 27300),
        ], officialRouteId: 'r0a',
      ),
      const Stage(id: 'stage-1', day: 1, order: 0, start: 'Kristiansand', end: 'Hirtshals', transport: StageTransport.ferry, distanceMeters: 0, durationSeconds: 3 * 3600 + 15 * 60),
      const Stage(id: 'stage-2', day: 1, order: 1, start: 'Hirtshals', end: 'Aalborg', transport: StageTransport.motorcycle, distanceMeters: 71000, durationSeconds: 3900),
      const Stage(id: 'stage-3', day: 2, order: 0, start: 'Aalborg', end: 'Skagen', transport: StageTransport.motorcycle, distanceMeters: 108000, durationSeconds: 6600),
    ];
    final trip = Trip(
      id: 'trip-demo',
      name: 'Norge → Danmark',
      startDate: DateTime(now.year, now.month, now.day),
      endDate: DateTime(now.year, now.month, now.day + 4),
      start: 'Bergen',
      end: 'Skagen',
      status: TripStatus.active,
      stages: stages,
      offlineReady: true,
      participants: const [
        Participant(id: 'p1', name: 'Rengelse', role: 'owner', online: true),
        Participant(id: 'p2', name: 'Marius', online: true),
        Participant(id: 'p3', name: 'Lise', online: false),
      ],
    );
    trips = [trip];
    activeTrip = trip;
    messages = [
      ChatMessage(id: 'm1', sender: 'Marius', text: 'Klar for avgang 08:00?', sentAt: now.subtract(const Duration(minutes: 18))),
      ChatMessage(id: 'm2', sender: 'Du', text: 'Jepp. Vi møtes ved bensinstasjonen.', sentAt: now.subtract(const Duration(minutes: 11)), mine: true),
    ];
    pois = const [
      PoiItem(id: 'poi-1', name: 'Circle K Mandal', category: 'Drivstoff', distanceMeters: 23800),
      PoiItem(id: 'poi-2', name: 'Fjordkafé', category: 'Kaffe', distanceMeters: 41700),
      PoiItem(id: 'poi-3', name: 'Kristiansand fergeterminal', category: 'Ferge', distanceMeters: 62000),
    ];
    weather = const [
      WeatherPoint(label: '08', temperature: 12, wind: 4, precipitation: .1),
      WeatherPoint(label: '11', temperature: 15, wind: 5, precipitation: .0),
      WeatherPoint(label: '14', temperature: 17, wind: 7, precipitation: .3),
      WeatherPoint(label: '17', temperature: 14, wind: 8, precipitation: 1.2),
    ];
  }

  List<Map<String, dynamic>> _unwrapList(Map<String, dynamic> result) {
    final data = result['data'] ?? result['result'] ?? result;
    if (data is List) return data.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    if (data is Map && data['items'] is List) return (data['items'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    return const [];
  }


  Object? _unwrapScalar(Map<String, dynamic> result) => result['data'] ?? result['result'];

  PublishedRoutePhoto _publishedRoutePhotoFromLooseJson(Map<String, dynamic> photo) => PublishedRoutePhoto(
        id: photo['id']?.toString() ?? '',
        url: (photo['signed_url'] ?? photo['storage_path'])?.toString() ?? '',
        caption: photo['caption']?.toString() ?? '',
        lat: (photo['lat'] as num?)?.toDouble(),
        lon: (photo['lon'] as num?)?.toDouble(),
        position: (photo['position'] as num? ?? 0).round(),
      );

  PublishedRoute _publishedRouteFromLooseJson(Map<String, dynamic> json) {
    final geometry = (json['geometry'] as List? ?? const [])
        .whereType<List>()
        .where((point) => point.length >= 2 && point[0] is num && point[1] is num)
        .map((point) => GeoPoint(lon: (point[0] as num).toDouble(), lat: (point[1] as num).toDouble()))
        .toList(growable: false);
    final profile = json['profiles'];
    final author = profile is Map ? (profile['display_name']?.toString() ?? 'GoVia-bruker') : 'GoVia-bruker';
    RouteRating? parseRating(Object? raw) {
      if (raw is! Map) return null;
      double number(Object? value) => value is num ? value.toDouble() : double.tryParse(value?.toString() ?? '') ?? 0;
      return RouteRating(
        experience: number(raw['experience']),
        scenery: number(raw['scenery']),
        surface: number(raw['surface']),
      );
    }
    final ratingSummary = json['rating_summary'];
    final photos = (json['published_route_photos'] as List? ?? const [])
        .whereType<Map>()
        .map((photo) => _publishedRoutePhotoFromLooseJson(Map<String, dynamic>.from(photo)))
        .where((photo) => photo.url.isNotEmpty)
        .toList(growable: false)
      ..sort((a, b) => a.position.compareTo(b.position));
    final rawTransport = json['transport_mode']?.toString() ?? 'car';
    final transport = StageTransport.values.where((value) => value.name == rawTransport).firstOrNull ?? StageTransport.car;
    return PublishedRoute(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Rute',
      authorName: author,
      transport: transport,
      start: json['start_label']?.toString() ?? '',
      end: json['end_label']?.toString() ?? '',
      distanceMeters: (json['distance_m'] as num? ?? 0).round(),
      durationSeconds: (json['duration_s'] as num? ?? 0).round(),
      description: json['description']?.toString() ?? '',
      geometry: geometry,
      tags: (json['tags'] as List? ?? const []).map((value) => value.toString()).toList(growable: false),
      photos: photos,
      saved: json['saved'] == true || ((json['published_route_favorites'] as List? ?? const []).isNotEmpty),
      ratingCount: ratingSummary is Map ? (ratingSummary['count'] as num? ?? 0).round() : 0,
      rating: parseRating(ratingSummary),
      myRating: parseRating(json['my_rating']),
      allowRatings: profile is Map ? profile['allow_route_ratings'] != false : true,
      authorId: json['author_id']?.toString() ?? '',
      visibility: json['visibility']?.toString() ?? 'public',
      status: json['status']?.toString() ?? 'published',
      sourceTripId: json['source_trip_id']?.toString(),
      sourceStageId: json['source_stage_id']?.toString(),
    );
  }

  UserProfile _profileFromLooseJson(Map<String, dynamic> json, {required String fallbackEmail}) {
    final rawTransport = (json['preferred_transport_mode'] ?? json['preferredTransportMode'] ?? 'motorcycle').toString();
    final preferred = StageTransport.values.where((value) => value.name == rawTransport).firstOrNull ?? StageTransport.motorcycle;
    return UserProfile(
      id: (json['id'] ?? auth.user?.id ?? '').toString(),
      email: (json['email'] ?? fallbackEmail).toString(),
      displayName: (json['display_name'] ?? json['displayName'] ?? '').toString(),
      bio: (json['bio'] ?? '').toString(),
      location: (json['location'] ?? '').toString(),
      avatarUrl: (json['avatar_data'] ?? json['avatarUrl'])?.toString(),
      preferredTransport: preferred,
      unitSystem: (json['unit_system'] ?? json['unitSystem'] ?? 'metric').toString(),
      voiceEnabled: json['voice_enabled'] != false && json['voiceEnabled'] != false,
      locationSharing: (json['location_sharing'] ?? json['locationSharing'] ?? 'active_trip').toString(),
      profilePublic: json['profile_public'] != false && json['profilePublic'] != false,
      showPublishedRoutes: json['show_published_routes'] != false && json['showPublishedRoutes'] != false,
      allowRouteRatings: json['allow_route_ratings'] != false && json['allowRouteRatings'] != false,
    );
  }

  Map<String, dynamic> _profileToJson(UserProfile value) => {
        'id': value.id,
        'email': value.email,
        'display_name': value.displayName,
        'bio': value.bio,
        'location': value.location,
        'avatar_data': value.avatarUrl,
        'preferred_transport_mode': value.preferredTransport.name,
        'unit_system': value.unitSystem,
        'voice_enabled': value.voiceEnabled,
        'location_sharing': value.locationSharing,
        'profile_public': value.profilePublic,
        'show_published_routes': value.showPublishedRoutes,
        'allow_route_ratings': value.allowRouteRatings,
      };

  Trip _tripFromLooseJson(Map<String, dynamic> json, {bool includeLocalCompletion = true}) {
    final id = (json['id'] ?? json['trip_id'] ?? DateTime.now().microsecondsSinceEpoch).toString();
    final name = (json['name'] ?? json['title'] ?? 'Tur').toString();
    final start = (json['startLabel'] ?? json['start_label'] ?? json['start'] ?? 'Start').toString();
    final end = (json['destinationLabel'] ?? json['destination_label'] ?? json['destination'] ?? json['end_label'] ?? json['end'] ?? 'Mål').toString();
    final rawStatus = (json['status'] ?? '').toString().trim().toLowerCase();
    final locallyCompleted = includeLocalCompletion && (store.readJson('completed_trip_ids') ?? const <String, dynamic>{}).containsKey(id);
    final status = locallyCompleted
        ? TripStatus.completed
        : switch (rawStatus) {
            'active' || 'aktiv' => TripStatus.active,
            'completed' || 'complete' || 'fullført' || 'fullfort' => TripStatus.completed,
            'archived' || 'arkivert' => TripStatus.archived,
            _ => TripStatus.planned,
          };
    final startDate = _parseDate(json['startDate'] ?? json['start_date'] ?? json['createdAt'] ?? json['created_at']) ?? DateTime.now();
    var endDate = _parseDate(json['endDate'] ?? json['end_date'] ?? json['updatedAt'] ?? json['updated_at']) ?? startDate;
    if (locallyCompleted) {
      final completedAt = (store.readJson('completed_trip_ids') ?? const <String, dynamic>{})[id];
      endDate = _parseDate(completedAt) ?? endDate;
    }
    return Trip(id: id, name: name, startDate: startDate, endDate: endDate, start: start, end: end, status: status, ownerId: (json['ownerId'] ?? json['owner_id'] ?? '').toString());
  }

  StageStatus _stageStatusFromLooseValue(dynamic value) => switch (value?.toString().trim().toLowerCase()) {
        'active' || 'aktiv' => StageStatus.active,
        'completed' || 'complete' || 'fullført' || 'fullfort' => StageStatus.completed,
        _ => StageStatus.planned,
      };

  StageWaypointKind _waypointKindFromLooseValue(dynamic value, StageWaypointKind fallback) => switch (value?.toString().trim().toLowerCase()) {
        'via' || 'via_point' || 'viapoint' => StageWaypointKind.via,
        'stop' || 'stopp' => StageWaypointKind.stop,
        'poi' || 'point_of_interest' => StageWaypointKind.poi,
        _ => fallback,
      };

  StageWaypoint? _stageWaypointFromLooseJson(Map<String, dynamic> row, StageWaypointKind fallback, int index) {
    final location = _geoPointFromLooseValue(row['location'] ?? row['point'] ?? row['coordinates'] ?? row);
    final name = (row['name'] ?? row['label'] ?? row['title'] ?? '').toString().trim();
    if (name.isEmpty && location == null) return null;
    final rawDistance = row['distanceFromStartMeters'] ?? row['distance_from_start_meters'];
    final distanceFromStartMeters = rawDistance is num
        ? rawDistance.round()
        : (_parseDistanceMeters(row['distanceFromStart'] ?? row['distance_from_start'] ?? rawDistance) ?? 0);
    return StageWaypoint(
      id: (row['id'] ?? 'waypoint-$index').toString(),
      name: name.isEmpty ? 'Punkt ${index + 1}' : name,
      kind: _waypointKindFromLooseValue(row['kind'] ?? row['type'], fallback),
      location: location,
      category: (row['category'] ?? row['poiCategory'] ?? row['poi_category'] ?? '').toString(),
      note: (row['note'] ?? row['description'] ?? '').toString(),
      distanceFromStartMeters: distanceFromStartMeters,
    );
  }

  List<StageWaypoint> _stageWaypointsFromLooseJson(Map<String, dynamic> json, Map<String, dynamic> detail) {
    final out = <StageWaypoint>[];
    void addRows(dynamic raw, StageWaypointKind fallback) {
      if (raw is! List) return;
      for (final item in raw.whereType<Map>()) {
        final waypoint = _stageWaypointFromLooseJson(Map<String, dynamic>.from(item), fallback, out.length);
        if (waypoint != null && !out.any((existing) => existing.id == waypoint.id)) out.add(waypoint);
      }
    }
    addRows(json['waypoints'] ?? detail['waypoints'], StageWaypointKind.via);
    addRows(json['stops'] ?? detail['stops'], StageWaypointKind.stop);
    addRows(json['pois'] ?? json['poi'] ?? detail['pois'] ?? detail['poi'], StageWaypointKind.poi);
    return out;
  }

  Stage _stageFromLooseJson(Map<String, dynamic> json) {
    final row = (json['rowData'] ?? json['row_data']) is List ? List<dynamic>.from((json['rowData'] ?? json['row_data']) as List) : <dynamic>[];
    final detailRaw = json['detailData'] ?? json['detail_data'];
    final detail = detailRaw is Map ? Map<String, dynamic>.from(detailRaw) : <String, dynamic>{};
    final position = (json['position'] as num? ?? 0).round();
    final routeLabel = row.length > 1 ? row[1]?.toString() ?? '' : '';
    final routeParts = routeLabel.split('→').map((value) => value.trim()).where((value) => value.isNotEmpty).toList(growable: false);
    final routes = (detail['routes'] as List? ?? const []).whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList(growable: false);
    final selectedRoute = (detail['selectedRoute'] ?? detail['selected_route'])?.toString();
    final start = routeParts.isNotEmpty ? routeParts.first : _routeEndpoint(routes, first: true) ?? 'Start';
    final end = routeParts.length > 1 ? routeParts.last : _routeEndpoint(routes, first: false) ?? (row.length > 4 ? row[4]?.toString() ?? 'Mål' : 'Mål');
    final directRoutes = (json['routeCandidates'] ?? json['route_candidates']) as List?;
    final candidateRows = directRoutes != null
        ? directRoutes.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList(growable: false)
        : routes;
    final rawTransport = (json['transport'] ?? json['transportMode'] ?? json['transport_mode'] ?? detail['transportMode'] ?? (row.length > 11 ? row[11] : null) ?? 'walking').toString();
    final directSelectedRoute = (json['officialRouteId'] ?? json['official_route_id'] ?? selectedRoute)?.toString();
    final candidates = candidateRows.map((route) => _routeCandidateFromDesktop(route, directSelectedRoute)).toList(growable: false);
    return Stage(
      id: (json['id'] ?? (row.length > 10 ? row[10] : null) ?? 'stage-$position').toString(),
      day: _parseDay(json['day'] ?? (row.isNotEmpty ? row[0] : null), position),
      order: (json['order'] as num? ?? position).round(),
      name: (json['name'] ?? json['title'] ?? '').toString(),
      status: _stageStatusFromLooseValue(json['status']),
      start: (json['start'] ?? json['startLabel'] ?? json['start_label'] ?? start).toString(),
      end: (json['end'] ?? json['endLabel'] ?? json['end_label'] ?? end).toString(),
      transport: _transportFromLooseValue(rawTransport),
      distanceMeters: (json['distanceMeters'] as num?)?.round() ?? _parseDistanceMeters(json['distance'] ?? (row.length > 2 ? row[2] : null)) ?? (candidates.firstOrNull?.distanceMeters ?? 0),
      durationSeconds: (json['durationSeconds'] as num?)?.round() ?? _parseDurationSeconds(json['duration'] ?? (row.length > 3 ? row[3] : null)) ?? (candidates.firstOrNull?.durationSeconds ?? 0),
      routeCandidates: candidates,
      officialRouteId: directSelectedRoute ?? candidates.where((candidate) => candidate.official).firstOrNull?.id,
      routeProfile: (json['routeProfile'] ?? json['route_profile'] ?? detail['routeProfile'] ?? detail['route_profile'] ?? 'fastest').toString(),
      routePreferences: RoutePreferences.fromJson(
        (json['routePreferences'] ?? json['route_preferences'] ?? detail['routePreferences'] ?? detail['route_preferences']) is Map
            ? Map<String, dynamic>.from((json['routePreferences'] ?? json['route_preferences'] ?? detail['routePreferences'] ?? detail['route_preferences']) as Map)
            : null,
      ),
      waypoints: _stageWaypointsFromLooseJson(json, detail),
    );
  }

  RouteCandidate _routeCandidateFromDesktop(Map<String, dynamic> route, String? selectedRoute) {
    final id = (route['id'] ?? 'route-${route.hashCode}').toString();
    final geometry = (route['geometry'] as List? ?? const [])
        .map(_geoPointFromLooseValue)
        .whereType<GeoPoint>()
        .toList(growable: false);
    final maneuvers = (route['maneuvers'] as List? ?? const [])
        .whereType<Map>()
        .map((raw) {
          final row = Map<String, dynamic>.from(raw);
          final location = _geoPointFromLooseValue(row['location'] ?? row['point']);
          if (location == null) return null;
          return NavigationManeuver(
            id: (row['id'] ?? 'maneuver-${row['sequence'] ?? 0}').toString(),
            sequence: (row['sequence'] as num? ?? 0).round(),
            type: (row['type'] ?? 'turn').toString(),
            modifier: (row['modifier'] ?? '').toString(),
            instruction: (row['instruction'] ?? 'Fortsett').toString(),
            location: location,
            roadName: (row['roadName'] ?? row['road_name'] ?? '').toString(),
            roadRef: (row['roadRef'] ?? row['road_ref'] ?? '').toString(),
            distanceMeters: (row['distanceMeters'] as num? ?? row['distance_meters'] as num? ?? 0).round(),
            durationSeconds: (row['durationSeconds'] as num? ?? row['duration_seconds'] as num? ?? 0).round(),
            distanceFromStartMeters: (row['distanceFromStartMeters'] as num? ?? row['distance_from_start_meters'] as num? ?? 0).round(),
            shapeIndex: (row['shapeIndex'] as num? ?? row['pathIndex'] as num?)?.round(),
            exit: (row['exit'] as num?)?.round(),
            source: (row['source'] ?? route['guidanceSource'] ?? route['guidance_source'] ?? 'none').toString(),
            confidence: (row['confidence'] as num? ?? 0).toDouble(),
          );
        })
        .whereType<NavigationManeuver>()
        .toList(growable: false);
    return RouteCandidate(
      id: id,
      name: (route['name'] ?? 'Rute').toString(),
      distanceMeters: _parseDistanceMeters(route['distance']) ?? (route['distanceMeters'] as num? ?? 0).round(),
      durationSeconds: _parseDurationSeconds(route['duration']) ?? (route['durationSeconds'] as num? ?? 0).round(),
      geometry: geometry,
      maneuvers: maneuvers,
      speedLimitSections: RouteSpeedLimitSection.fromRouteJson(route, geometry),
      guidanceSource: (route['guidanceSource'] ?? route['guidance_source'] ?? (maneuvers.isEmpty ? 'none' : 'handoff')).toString(),
      official: selectedRoute == id || route['official'] == true || route['status']?.toString().toLowerCase() == 'valgt',
    );
  }


  GeoPoint? _geoPointFromLooseValue(dynamic value) {
    if (value is List && value.length >= 2 && value[0] is num && value[1] is num) {
      return GeoPoint(lon: (value[0] as num).toDouble(), lat: (value[1] as num).toDouble());
    }
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final lat = map['lat'] ?? map['latitude'];
      final lon = map['lon'] ?? map['lng'] ?? map['longitude'];
      if (lat is num && lon is num) return GeoPoint(lat: lat.toDouble(), lon: lon.toDouble(), label: map['name']?.toString());
      final coord = map['coord'] ?? map['coordinates'];
      if (coord is List && coord.length >= 2 && coord[0] is num && coord[1] is num) {
        return GeoPoint(lon: (coord[0] as num).toDouble(), lat: (coord[1] as num).toDouble(), label: map['name']?.toString());
      }
    }
    return null;
  }

  String? _routeEndpoint(List<Map<String, dynamic>> routes, {required bool first}) {
    if (routes.isEmpty) return null;
    final points = routes.first['points'];
    if (points is! List || points.isEmpty) return null;
    final value = first ? points.first : points.last;
    if (value is Map) return (value['name'] ?? value['label'])?.toString();
    return null;
  }

  StageTransport _transportFromLooseValue(String raw) => switch (raw.trim().toLowerCase()) {
        'motorcycle' || 'mc' => StageTransport.motorcycle,
        'car' || 'driving' => StageTransport.car,
        'cycling' || 'bicycle' || 'bike' => StageTransport.cycling,
        'train' || 'rail' => StageTransport.train,
        'ferry' => StageTransport.ferry,
        _ => StageTransport.walking,
      };

  int _parseDay(dynamic value, int fallback) {
    if (value is num) return value.round();
    final match = RegExp(r'(\d+)').firstMatch(value?.toString() ?? '');
    return match == null ? fallback : int.tryParse(match.group(1)!) ?? fallback;
  }

  int? _parseDistanceMeters(dynamic value) {
    if (value is num) return value.round();
    final text = value?.toString().trim().toLowerCase().replaceAll(',', '.') ?? '';
    if (text.isEmpty || text == '—') return null;
    final number = double.tryParse(RegExp(r'[0-9]+(?:\.[0-9]+)?').firstMatch(text)?.group(0) ?? '');
    if (number == null) return null;
    return text.contains('km') ? (number * 1000).round() : number.round();
  }

  int? _parseDurationSeconds(dynamic value) {
    if (value is num) return value.round();
    final text = value?.toString().trim().toLowerCase() ?? '';
    if (text.isEmpty || text == '—') return null;
    final clock = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text);
    if (clock != null) return (int.parse(clock.group(1)!) * 60 + int.parse(clock.group(2)!)) * 60;
    final hours = RegExp(r'([0-9]+(?:[.,][0-9]+)?)\s*(?:t|h|time)').firstMatch(text);
    final minutes = RegExp(r'(\d+)\s*(?:m|min)').firstMatch(text);
    if (hours == null && minutes == null) return null;
    final h = double.tryParse((hours?.group(1) ?? '0').replaceAll(',', '.')) ?? 0;
    final m = int.tryParse(minutes?.group(1) ?? '0') ?? 0;
    return (h * 3600).round() + m * 60;
  }

  DateTime? _parseDate(dynamic value) {
    if (value is DateTime) return value;
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    return DateTime.tryParse(text)?.toLocal();
  }

  bool _canBeActiveTrip(Trip trip) => trip.status == TripStatus.active || trip.status == TripStatus.planned;

  Trip _copyTrip(Trip trip, {DateTime? endDate, TripStatus? status, List<Stage>? stages}) => Trip(
        id: trip.id,
        name: trip.name,
        startDate: trip.startDate,
        endDate: endDate ?? trip.endDate,
        start: trip.start,
        end: trip.end,
        status: status ?? trip.status,
        ownerId: trip.ownerId,
        stages: stages ?? trip.stages,
        participants: trip.participants,
        offlineReady: trip.offlineReady,
      );

  List<Trip> _mergeLocalTripSnapshots(List<Trip> baseTrips) {
    final snapshots = store.readJson('local_trip_snapshots') ?? const <String, dynamic>{};
    final byId = <String, Trip>{for (final trip in baseTrips) trip.id: trip};
    for (final entry in snapshots.entries) {
      if (entry.value is! Map) continue;
      final local = _tripFromSnapshot(Map<String, dynamic>.from(entry.value as Map));
      if (local.id.isEmpty) continue;
      final current = byId[local.id];
      if (current == null || (current.stages.isEmpty && local.stages.isNotEmpty) || local.ownerId.isEmpty) {
        byId[local.id] = local;
      }
    }
    final result = byId.values.toList(growable: false);
    result.sort((a, b) => b.startDate.compareTo(a.startDate));
    return result;
  }

  Future<void> _persistLocalTripSnapshot(Trip trip) async {
    final snapshots = store.readJson('local_trip_snapshots') ?? <String, dynamic>{};
    snapshots[trip.id] = _tripToSnapshot(trip);
    await store.writeJson('local_trip_snapshots', snapshots);
  }

  Future<void> _removeLocalTripSnapshot(String tripId) async {
    final snapshots = store.readJson('local_trip_snapshots') ?? <String, dynamic>{};
    if (snapshots.remove(tripId) != null) await store.writeJson('local_trip_snapshots', snapshots);
  }

  List<Trip> _mergeCompletedSnapshots(List<Trip> cloudTrips) {
    final snapshots = store.readJson('completed_trip_snapshots') ?? const <String, dynamic>{};
    final byId = <String, Trip>{for (final trip in cloudTrips) trip.id: trip};
    for (final entry in snapshots.entries) {
      if (entry.value is! Map) continue;
      final snapshot = _tripFromSnapshot(Map<String, dynamic>.from(entry.value as Map));
      final cloud = byId[entry.key];
      if (cloud == null) {
        byId[entry.key] = snapshot;
      } else if (cloud.status == TripStatus.completed && cloud.stages.isEmpty && snapshot.stages.isNotEmpty) {
        byId[entry.key] = _copyTrip(cloud, stages: snapshot.stages, endDate: snapshot.endDate);
      }
    }
    final result = byId.values.toList(growable: false);
    result.sort((a, b) => b.startDate.compareTo(a.startDate));
    return result;
  }

  Map<String, dynamic> _tripToSnapshot(Trip trip) => {
        'id': trip.id,
        'name': trip.name,
        'startDate': trip.startDate.toIso8601String(),
        'endDate': trip.endDate.toIso8601String(),
        'start': trip.start,
        'end': trip.end,
        'status': trip.status.name,
        'ownerId': trip.ownerId,
        'stages': [for (final stage in trip.stages) _stageToSnapshot(stage)],
      };

  Map<String, dynamic> _stageToSnapshot(Stage stage) => {
        'id': stage.id,
        'day': stage.day,
        'order': stage.order,
        'name': stage.name,
        'status': stage.status.name,
        'routeId': stage.officialRouteId ?? stage.id,
        'start': stage.start,
        'end': stage.end,
        'transport': stage.transport.name,
        'distanceMeters': stage.distanceMeters,
        'waypoints': stage.waypoints.map((item) => item.toJson()).toList(growable: false),
        'durationSeconds': stage.durationSeconds,
        'officialRouteId': stage.officialRouteId,
        'routeProfile': stage.routeProfile,
        'routePreferences': stage.routePreferences.toJson(),
        'routeCandidates': [
          for (final route in stage.routeCandidates)
            {
              'id': route.id,
              'name': route.name,
              'distanceMeters': route.distanceMeters,
              'durationSeconds': route.durationSeconds,
              'official': route.official,
              'guidanceSource': route.guidanceSource,
              'geometry': [for (final point in route.geometry) [point.lon, point.lat]],
              'maneuvers': [
                for (final maneuver in route.maneuvers) maneuver.toJson()
              ],
              'speedLimitSections': [for (final section in route.speedLimitSections) section.toJson()],
            }
        ],
      };

  Trip _tripFromSnapshot(Map<String, dynamic> json) => Trip(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? 'Tur',
        startDate: _parseDate(json['startDate']) ?? DateTime.now(),
        endDate: _parseDate(json['endDate']) ?? DateTime.now(),
        start: json['start']?.toString() ?? 'Start',
        end: json['end']?.toString() ?? 'Mål',
        status: TripStatus.values.where((value) => value.name == json['status']).firstOrNull ?? TripStatus.completed,
        ownerId: json['ownerId']?.toString() ?? '',
        stages: (json['stages'] as List? ?? const []).whereType<Map>().map((row) {
          final map = Map<String, dynamic>.from(row);
          final routes = (map['routeCandidates'] as List? ?? const []).whereType<Map>().map((routeRow) {
            final route = Map<String, dynamic>.from(routeRow);
            final geometry = (route['geometry'] as List? ?? const []).whereType<List>().where((p) => p.length >= 2 && p[0] is num && p[1] is num).map((p) => GeoPoint(lon: (p[0] as num).toDouble(), lat: (p[1] as num).toDouble())).toList(growable: false);
            final maneuvers = (route['maneuvers'] as List? ?? const []).whereType<Map>().map((mRow) {
              final maneuver = Map<String, dynamic>.from(mRow);
              final location = maneuver['location'];
              final point = location is List && location.length >= 2 && location[0] is num && location[1] is num
                  ? GeoPoint(lon: (location[0] as num).toDouble(), lat: (location[1] as num).toDouble())
                  : const GeoPoint(lon: 0, lat: 0);
              return NavigationManeuver(
                id: maneuver['id']?.toString() ?? '',
                sequence: (maneuver['sequence'] as num? ?? 0).round(),
                type: maneuver['type']?.toString() ?? 'turn',
                modifier: maneuver['modifier']?.toString() ?? '',
                instruction: maneuver['instruction']?.toString() ?? '',
                roadName: maneuver['roadName']?.toString() ?? '',
                roadRef: maneuver['roadRef']?.toString() ?? '',
                distanceMeters: (maneuver['distanceMeters'] as num? ?? 0).round(),
                durationSeconds: (maneuver['durationSeconds'] as num? ?? 0).round(),
                distanceFromStartMeters: (maneuver['distanceFromStartMeters'] as num? ?? 0).round(),
                shapeIndex: (maneuver['shapeIndex'] as num? ?? maneuver['pathIndex'] as num?)?.round(),
                exit: maneuver['exit'] is num ? (maneuver['exit'] as num).round() : null,
                source: maneuver['source']?.toString() ?? 'none',
                confidence: (maneuver['confidence'] as num? ?? 0).toDouble(),
                location: point,
              );
            }).toList(growable: false);
            return RouteCandidate(
              id: route['id']?.toString() ?? '',
              name: route['name']?.toString() ?? 'Rute',
              distanceMeters: (route['distanceMeters'] as num? ?? 0).round(),
              durationSeconds: (route['durationSeconds'] as num? ?? 0).round(),
              geometry: geometry,
              maneuvers: maneuvers,
              speedLimitSections: RouteSpeedLimitSection.fromRouteJson(route, geometry),
              guidanceSource: route['guidanceSource']?.toString() ?? 'none',
              official: route['official'] == true,
            );
          }).toList(growable: false);
          return Stage(
            id: map['id']?.toString() ?? '',
            day: (map['day'] as num? ?? 0).round(),
            order: (map['order'] as num? ?? 0).round(),
            name: map['name']?.toString() ?? '',
            status: _stageStatusFromLooseValue(map['status']),
            start: map['start']?.toString() ?? 'Start',
            end: map['end']?.toString() ?? 'Mål',
            transport: _transportFromLooseValue(map['transport']?.toString() ?? 'walking'),
            distanceMeters: (map['distanceMeters'] as num? ?? 0).round(),
            durationSeconds: (map['durationSeconds'] as num? ?? 0).round(),
            routeCandidates: routes,
            officialRouteId: map['officialRouteId']?.toString(),
            routeProfile: map['routeProfile']?.toString() ?? 'fastest',
            routePreferences: RoutePreferences.fromJson(
              map['routePreferences'] is Map ? Map<String, dynamic>.from(map['routePreferences'] as Map) : null,
            ),
            waypoints: _stageWaypointsFromLooseJson(map, const <String, dynamic>{}),
          );
        }).toList(growable: false),
      );

  Future<void> _flushPendingTripStatusUpdates() async {
    if (!auth.signedIn) return;
    final pending = store.readJson('pending_trip_status_updates') ?? <String, dynamic>{};
    if (pending.isEmpty) return;
    final remaining = <String, dynamic>{...pending};
    for (final entry in pending.entries) {
      try {
        final currentResult = await api.domain('trip', 'getById', [entry.key]);
        final currentRaw = _unwrapScalar(currentResult);
        if (currentRaw is! Map) {
          remaining.remove(entry.key);
          continue;
        }
        final current = Map<String, dynamic>.from(currentRaw);
        final meta = entry.value is Map ? Map<String, dynamic>.from(entry.value as Map) : <String, dynamic>{};
        current['status'] = meta['status'] ?? 'Fullført';
        if (meta['completedAt'] != null) {
          current['endDate'] = meta['completedAt'];
        }
        await api.domain('trip', 'update', [current]);
        remaining.remove(entry.key);
      } catch (_) {
        // Keep queued. Offline completion must not disappear from local history.
      }
    }
    await store.writeJson('pending_trip_status_updates', remaining);
  }

}

extension FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
