import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../../app/app_routes.dart';
import '../../../app/app_scope.dart';
import '../../../core/widgets/govia_widgets.dart';
import '../../../domain/models.dart';
import '../data/media_selection.dart';
import '../data/media_gallery.dart';
import '../data/shared_media_api.dart';
import '../data/shared_media_transfers.dart';
import 'media_transfers_screen.dart';
import 'media_gallery_view.dart';
import 'media_workspace_layout.dart';
import 'selected_media_preview.dart';

class MediaUploadArgs {
  const MediaUploadArgs({this.tripId, this.stageId, this.showGallery = false});
  final bool showGallery;
  final String? tripId;
  final String? stageId;

  factory MediaUploadArgs.forStage(String stageId, List<Trip> trips, {bool showGallery = false}) {
    final parents = trips.where((trip) => trip.stages.any((stage) => stage.id == stageId)).toList();
    return MediaUploadArgs(tripId: parents.length == 1 ? parents.single.id : null, stageId: stageId, showGallery: showGallery);
  }
}

// The route is tied to the account that opened it. No draft is persisted.
class MediaUploadWorkspace extends StatefulWidget {
  const MediaUploadWorkspace({super.key, this.args = const MediaUploadArgs()});
  final MediaUploadArgs args;

  @override
  State<MediaUploadWorkspace> createState() => _MediaUploadWorkspaceState();
}

class _MediaUploadWorkspaceState extends State<MediaUploadWorkspace> {
  String? _owner;
  int? _generation;
  bool _initialized = false;
  bool _invalidated = false;
  SharedMediaTransfers? _transfers;
  MediaGallery? _gallery;
  MediaGallery? _duplicateGallery;

  @override
  void dispose() { _gallery?.api.abort(); _duplicateGallery?.api.abort(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final current = state.auth.user?.id;
    if (!_initialized) {
      _owner = current;
      _generation = state.mediaWorkspaceSessionGeneration;
      _initialized = true;
    }
    if (_owner != current || !state.auth.signedIn || current == null || _generation != state.mediaWorkspaceSessionGeneration) {
      _invalidated = true;
    }
    if (_invalidated) {
      _gallery?.api.abort();
      _duplicateGallery?.api.abort();
      return const MediaWorkspaceLayout(title: 'Last opp medier', children: [
        MediaWorkspaceNotice('Logg inn og åpne medieopplasting på nytt.'),
      ]);
    }
    final owner = _owner!;
    bool sessionCurrent() => mounted && !_invalidated && state.auth.signedIn && state.auth.user?.id == owner &&
        state.mediaWorkspaceSessionGeneration == _generation;
    _transfers ??= state.mediaRuntime.controller;
    _gallery ??= MediaGallery(owner: owner, isCurrent: sessionCurrent,
      api: SharedMediaApi(isCurrent: sessionCurrent, token: (refresh) => state.auth.mediaAccessToken(owner, refresh: refresh)));
    _duplicateGallery ??= MediaGallery(owner: owner, isCurrent: sessionCurrent,
      api: SharedMediaApi(isCurrent: sessionCurrent, token: (refresh) => state.auth.mediaAccessToken(owner, refresh: refresh)));
    return MediaUploadScreen(
      gallery: _gallery,
      duplicateGallery: _duplicateGallery,
      participants: (id) => state.trips.where((t) => t.id == id).expand((t) => t.participants).toList(),
      args: widget.args,
      transfers: _transfers,
      loadTrips: () => state.loadMediaWorkspaceTrips(owner),
      loadStages: (id) => state.loadMediaWorkspaceStages(owner, id),
      isCurrent: () => !_invalidated && state.auth.signedIn && state.auth.user?.id == owner &&
          state.mediaWorkspaceSessionGeneration == _generation,
    );
  }
}

enum _Destination { privateCloud, shared }

class MediaUploadScreen extends StatefulWidget {
  const MediaUploadScreen({super.key, required this.loadTrips, required this.loadStages, this.args = const MediaUploadArgs(), this.selectionSource, this.isCurrent, this.transfers, this.gallery, this.duplicateGallery, this.participants});
  final MediaGallery? gallery, duplicateGallery;
  final List<Participant> Function(String)? participants;
  final SharedMediaTransfers? transfers;
  final MediaSelectionSource? selectionSource;
  final bool Function()? isCurrent;
  final Future<List<Trip>> Function() loadTrips;
  final Future<List<Stage>> Function(String tripId) loadStages;
  final MediaUploadArgs args;

  @override
  State<MediaUploadScreen> createState() => _MediaUploadScreenState();
}

class _MediaUploadScreenState extends State<MediaUploadScreen> with WidgetsBindingObserver {
  late int _tab;
  _Destination _destination = _Destination.shared;
  bool _wifiOnly = true;
  List<Trip> _trips = const [];
  List<Stage> _stages = const [];
  String? _tripId;
  String? _stageId;
  bool _loadingTrips = true;
  bool _loadingStages = false;
  bool _tripError = false;
  bool _stageError = false;
  bool _missingContext = false;
  int _tripRequest = 0;
  int _stageRequest = 0;
  late final MediaSelectionSource _selectionSource;
  final List<SelectedMedia> _selected = [];
  SelectedMedia? _preview;
  bool _selecting = false;
  String? _selectionNotice;
  final Set<String> _duplicates = {};
  bool _checkingDuplicates = false;
  String? _duplicateNotice;
  int _duplicateRequest = 0;
  List<SelectedMedia> get _uploadCandidates => _selected.where((file) => !_duplicates.contains(file.path)).toList();

  void _resetDuplicates() {
    _duplicates.clear();
    _duplicateNotice = null;
    _duplicateRequest++;
    _checkingDuplicates = false;
  }

  /// The registry is read before accepting a batch when online. A missing
  /// checksum is unknown, never a filename/size-based duplicate. The runtime
  /// repeats the check on staged bytes before reservation (including offline).
  Future<void> _refreshDuplicates() async {
    if (!_current || _tab != 0) return;
    final gallery = widget.duplicateGallery ?? widget.gallery;
    final trip = _tripId;
    final engine = _transfers;
    final files = List<SelectedMedia>.of(_selected);
    if (_destination != _Destination.shared || gallery == null || trip == null || engine == null || files.isEmpty) {
      setState(_resetDuplicates);
      return;
    }
    if (_checkingDuplicates) return;
    final request = ++_duplicateRequest;
    setState(() { _checkingDuplicates = true; _duplicates.clear(); _duplicateNotice = null; });
    bool current() => _current && _duplicateRequest == request && _tripId == trip;
    try {
      if (!await engine.networkAllowed(_wifiOnly)) {
        if (current()) setState(() => _duplicateNotice = 'Duplikatkontroll fortsetter når nettverket er tilgjengelig.');
        return;
      }
      final index = await gallery.duplicateIndex(trip, local: engine.confirmedFingerprints);
      if (!current()) return;
      final matches = <String>{};
      var unknown = false;
      for (final file in files) {
        if (!current()) return;
        if (index.hasUnknownSize(file.bytes)) unknown = true;
        if (!index.hasKnownSize(file.bytes)) continue;
        try {
          final digest = await sha256.bind(File(file.path).openRead().map((bytes) {
            if (!current()) throw StateError('Kontrollen er avsluttet.');
            return bytes;
          })).first;
          if (index.contains(file.bytes, digest.toString())) matches.add(file.path);
        } on FileSystemException { unknown = true; }
      }
      if (current()) {
        setState(() {
          _duplicates.addAll(matches);
          _duplicateNotice = unknown ? 'Noen eksisterende filer mangler kontrollsum. Disse kan ikke kontrolleres sikkert.' : null;
        });
      }
    } catch (_) {
      if (current()) setState(() => _duplicateNotice = 'Duplikatkontroll ikke tilgjengelig. Prøver igjen før overføring.');
    } finally {
      if (current()) setState(() => _checkingDuplicates = false);
    }
  }

  SharedMediaTransfers? get _transfers => widget.transfers;
  bool get _busy => _transfers?.busy == true;
  StreamSubscription<List<ConnectivityResult>>? _networkChanges;
  bool get _locked => _selecting || _busy || _checkingDuplicates;
  bool get _canUpload => _current && !_locked && _transfers?.loaded == true &&
      _destination == _Destination.shared && _uploadCandidates.isNotEmpty && _tripId != null &&
      !_loadingTrips && !_tripError && !_loadingStages && !_stageError && !_missingContext;

  Future<void> _startUpload() async {
    if (!_canUpload) return;
    final trip = _trips.firstWhere((t) => t.id == _tripId);
    final files = _uploadCandidates;
    setState(() => _preview = null);
    await _transfers!.start(files, tripId: trip.id, tripName: trip.name,
      stageId: _stageId, wifiOnly: _wifiOnly, onAccepted: () {
        if (_current) setState(() { _selected.clear(); _selectionNotice = null; _resetDuplicates(); });
      });
  }

  void _transferChanged() { if (_current) setState(() {}); }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _transfers?.setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    _duplicateRequest++;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_networkChanges?.cancel());
    _transfers?.removeListener(_transferChanged);
    super.dispose();
  }

  bool get _current => mounted && (widget.isCurrent?.call() ?? true);

  Future<void> _chooseCamera() async {
    if (!_current || _locked) return;
    final video = await showModalBottomSheet<bool>(context: context, builder: (context) => SafeArea(child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.camera_alt_outlined), title: const Text('Ta bilde'), onTap: () => Navigator.pop(context, false)),
        ListTile(leading: const Icon(Icons.videocam_outlined), title: const Text('Ta opp video'), onTap: () => Navigator.pop(context, true)),
      ],
    )));
    if (video != null && _current) await _pick(cameraVideo: video);
  }

  Future<void> _pick({bool? cameraVideo}) async {
    if (!_current || _locked) return;
    setState(() { _selecting = true; _selectionNotice = null; _preview = null; });
    try {
      List<XFile> files;
      String? warning;
      if (cameraVideo == null) {
        files = await _selectionSource.gallery();
      } else {
        try {
          final file = await _selectionSource.camera(video: cameraVideo);
          files = file == null ? [] : [file];
        } on MediaCaptureSaveException catch (failure) {
          files = [failure.file];
          warning = 'Kameraopptaket kunne ikke lagres i galleriet. Filen kan være midlertidig; kontroller lagringsplass og tillatelser.';
        }
      }
      if (!_current) return;
      final known = _selected.map((media) => media.path).toSet();
      final added = <SelectedMedia>[];
      var rejected = 0;
      for (final file in files) {
        if (!_current) return;
        if (!known.add(file.path)) continue;
        try {
          added.add(await SelectedMedia.fromFile(file, video: cameraVideo));
        } catch (_) { rejected++; }
      }
      if (!_current) return;
      setState(() {
        _selected.addAll(added);
        _selectionNotice = [if (warning != null) warning, if (rejected > 0) '$rejected filer kunne ikke leses eller har ukjent medietype.'].join(' ');
      });
    } on MediaSelectionException catch (error) {
      if (_current) setState(() => _selectionNotice = error.message);
    } catch (_) {
      if (_current) setState(() => _selectionNotice = 'Kunne ikke velge medier. Kontroller tilgang til kamera eller galleri.');
    } finally {
      if (_current) {
        setState(() => _selecting = false);
        unawaited(_refreshDuplicates());
      }
    }
  }

  void _remove(SelectedMedia media) {
    if (!_current || _locked) return;
    setState(() {
      _selected.remove(media);
      _duplicates.remove(media.path);
      if (_preview == media) _preview = null;
      if (_selected.isEmpty) _resetDuplicates();
    });
  }

  void _openWorkspace(String route) {
    if (!_current || _selecting || _checkingDuplicates || (_busy && route != AppRoutes.mediaTransfers)) return;
    setState(() => _preview = null);
    if (route == AppRoutes.mediaTransfers && _transfers != null) {
      Navigator.pushNamed(context, route, arguments: _transfers);
    } else {
      Navigator.pushNamed(context, route);
    }
  }

  String get _selectionSummary {
    final count = _selected.length;
    if (count == 0) return '0 valgte filer';
    final total = _selected.fold<int>(0, (sum, media) => sum + media.bytes);
    return '${count == 1 ? '1 valgt fil' : '$count valgte filer'} · ${mediaSize(total)}';
  }

  @override
  void initState() {
    super.initState();
    _tab = widget.args.showGallery && widget.gallery != null ? 2 : 0;
    _selectionSource = widget.selectionSource ?? DeviceMediaSelectionSource();
    _loadTrips();
    final transfers = _transfers;
    if (transfers != null) {
      WidgetsBinding.instance.addObserver(this);
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      transfers.setForeground(lifecycle == null || lifecycle == AppLifecycleState.resumed);
      transfers.addListener(_transferChanged);
      if (!transfers.loaded && !transfers.busy) unawaited(transfers.load());
      if (!transfers.automaticRecovery) {
        _networkChanges = Connectivity().onConnectivityChanged.listen((results) {
          transfers.networkChanged(connected: results.any((r) => r != ConnectivityResult.none),
            wifi: results.contains(ConnectivityResult.wifi));
        }, onError: (Object _) {
          transfers.networkChanged(connected: false, wifi: false);
        });
      }
    }
  }

  Future<void> _loadTrips() async {
    final request = ++_tripRequest;
    ++_stageRequest;
    setState(() {
      _resetDuplicates();
      _loadingTrips = true;
      _tripError = false;
      _trips = const [];
      _tripId = null;
      _stages = const [];
      _stageId = null;
      _loadingStages = false;
      _stageError = false;
      _missingContext = false;
    });
    try {
      final trips = await widget.loadTrips();
      if (!_current || request != _tripRequest) return;
      final requested = widget.args.tripId;
      final exists = requested != null && trips.any((trip) => trip.id == requested);
      setState(() {
        _trips = trips;
        _loadingTrips = false;
        _missingContext = !exists && (requested != null || widget.args.stageId != null);
      });
      if (exists) await _selectTrip(requested, initialStage: widget.args.stageId);
    } catch (_) {
      if (!_current || request != _tripRequest) return;
      setState(() { _loadingTrips = false; _tripError = true; });
    }
  }

  Future<void> _selectTrip(String? id, {String? initialStage}) async {
    final request = ++_stageRequest;
    setState(() {
      _resetDuplicates();
      _tripId = id;
      _stageId = null;
      _stages = const [];
      _stageError = false;
      _loadingStages = id != null;
      _missingContext = false;
    });
    if (id == null) return;
    try {
      final stages = await widget.loadStages(id);
      if (!_current || request != _stageRequest || _tripId != id) return;
      setState(() {
        _stages = stages;
        _loadingStages = false;
        _stageId = stages.any((stage) => stage.id == initialStage) ? initialStage : null;
        _missingContext = initialStage != null && _stageId == null;
      });
      unawaited(_refreshDuplicates());
    } catch (_) {
      if (!_current || request != _stageRequest || _tripId != id) return;
      setState(() { _loadingStages = false; _stageError = true; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final gallery = widget.gallery;
    final tabs = gallery == null ? null : Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
      for (final (index, label) in ['Last opp', 'Mine opplastinger', 'Delte medier'].indexed)
        Expanded(child: Semantics(selected: _tab == index, child: TextButton(onPressed: _selecting || _checkingDuplicates ? null : () {
            setState(() { _tab = index; _preview = null; });
            if (index == 0) unawaited(_refreshDuplicates());
          },
          style: TextButton.styleFrom(foregroundColor: _tab == index ? colors.primary : colors.onSurfaceVariant),
          child: Column(mainAxisSize: MainAxisSize.min, children: [Text(label, textAlign: TextAlign.center), const SizedBox(height: 5),
            Container(height: 3, color: _tab == index ? colors.primary : Colors.transparent)])))),
    ]));
    if (gallery != null && _tab != 0) {
      return MediaWorkspaceLayout(title: 'Medier', header: tabs, actions: [
        IconButton(tooltip: 'Overføringer', icon: const Icon(Icons.history), onPressed: () => _openWorkspace(AppRoutes.mediaTransfers)),
      ], body: MediaGalleryView(key: ValueKey(_tab), gallery: gallery, own: _tab == 1,
        loadTrips: widget.loadTrips, loadStages: widget.loadStages, participants: widget.participants ?? (_) => const [],
        initialTrip: _tab == 1 ? null : (_tripId ?? widget.args.tripId), initialStage: _tab == 1 ? null : (_stageId ?? widget.args.stageId)), children: const []);
    }
    return MediaWorkspaceLayout(key: ValueKey('upload-${_transfers?.queueRunning == true}'), title: gallery == null ? 'Last opp medier' : 'Medier', header: tabs, actions: [
      IconButton(tooltip: 'Overføringer', icon: const Icon(Icons.history),
        onPressed: _selecting || _checkingDuplicates ? null : () => _openWorkspace(AppRoutes.mediaTransfers)),
    ], children: [
      if (_transfers?.queueRunning == true) ...[
        const SectionTitle('Opplasting pågår'),
        SharedQueueOverview(controller: _transfers!),
        for (final job in _transfers!.summaryJobs) SharedTransferTile(job: job, controller: _transfers),
        if (_transfers!.message != null) MediaWorkspaceNotice(_transfers!.message!),
        const MediaWorkspaceNotice('Du kan forlate siden. GoVia fortsetter opplastingen i bakgrunnen så langt Android tillater det.'),
      ] else ...[
      if (_transfers != null && _transfers!.jobs.any((job) => !job.terminal)) ...[
        const SectionTitle('Overføringer'),
        SharedQueueOverview(controller: _transfers!),
        for (final job in _transfers!.summaryJobs.where((job) => !job.terminal)) SharedTransferTile(job: job, controller: _transfers),
        const SizedBox(height: 12),
      ],
      const SectionTitle('Destinasjon'),
      Card(child: Padding(padding: const EdgeInsets.all(10), child: Wrap(spacing: 8, runSpacing: 4, children: [
        _destinationChoice(_Destination.shared, Icons.group_outlined, 'Del med tur'),
        _destinationChoice(_Destination.privateCloud, Icons.cloud_outlined, 'Privat skylagring'),
      ]))),
      if (_destination == _Destination.shared) _sharedOptions() else Card(child: Padding(
        padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.cloud_outlined), title: Text('Personlig skykonto'), subtitle: Text('Ingen konto tilgjengelig')),
          const Divider(),
          const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.folder_outlined), title: Text('Målmappe'), subtitle: Text('Velges etter tilkobling')),
          OutlinedButton.icon(onPressed: _locked ? null : () => _openWorkspace(AppRoutes.mediaCloudAccounts), icon: const Icon(Icons.settings_outlined), label: const Text('Skykontoer')),
        ]),
      )),
      const SizedBox(height: 10),
      const SectionTitle('Velg medier'),
      Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [
        Row(children: [
          Expanded(child: _sourceButton(Icons.camera_alt_outlined, 'Kamera', _chooseCamera)),
          const SizedBox(width: 10),
          Expanded(child: _sourceButton(Icons.photo_library_outlined, 'Galleri', () => _pick())),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: Text(_selectionSummary)),
          TextButton(onPressed: _locked || _selected.isEmpty ? null : () => setState(() { _selected.clear(); _preview = null; _selectionNotice = null; _resetDuplicates(); }), child: const Text('Fjern alle')),
        ]),
        if (_selecting || _checkingDuplicates) const LinearProgressIndicator(),
        if (_checkingDuplicates) const MediaWorkspaceNotice('Kontrollerer allerede opplastede filer …'),
        if (_duplicateNotice != null) MediaWorkspaceNotice(_duplicateNotice!),
        if (_selected.isNotEmpty && _tripId != null && (_duplicates.isNotEmpty || _duplicateNotice != null))
          TextButton(onPressed: _locked ? null : _refreshDuplicates, child: const Text('Kontroller på nytt')),
        if (_selectionNotice?.isNotEmpty == true) MediaWorkspaceNotice(_selectionNotice!),
        if (_selected.isEmpty && !_selecting) const MediaWorkspaceNotice('Velg bilder og videoer fra telefonen.'),
      ]))),
      for (final media in _selected)
        Card(key: ValueKey(media.path), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), child:
          SelectedMediaTile(key: ValueKey(media.path), media: media, source: _selectionSource,
            duplicate: _duplicates.contains(media.path),
            onPreview: _locked ? null : () => setState(() => _preview = media),
            onRemove: _locked ? null : () => _remove(media)))),
      if (_preview != null)
        Card(child: Padding(padding: const EdgeInsets.all(12), child: SelectedMediaPreview(
          key: ValueKey(_preview!.path), media: _preview!, onClose: () => setState(() => _preview = null)))),
      const SizedBox(height: 12),
      SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.wifi, color: colors.primary),
        title: const Text('Last kun opp via Wi-Fi'), value: _wifiOnly, onChanged: _locked ? null : (value) {
          setState(() => _wifiOnly = value);
          unawaited(_refreshDuplicates());
        }),
      const SizedBox(height: 10),
      if (_destination == _Destination.shared && _transfers != null) ...[
        if (_transfers!.quotaKnown) Text(_transfers!.availableBytes == null ? 'Ingen fast kvotegrense rapportert' : 'Ledig lagring: ${mediaSize(_transfers!.availableBytes!)}'),
        if (!_busy) TextButton(onPressed: _locked ? null : () => _transfers!.refreshQuota(_wifiOnly), child: const Text('Kontroller lagringskvote')),
        if (!_transfers!.loaded && !_busy) TextButton(onPressed: _locked ? null : _transfers!.load, child: const Text('Last overføringer på nytt')),
        if (_transfers!.message != null) MediaWorkspaceNotice(_transfers!.message!),
        if (_transfers!.jobs.isNotEmpty) OutlinedButton.icon(onPressed: () => _openWorkspace(AppRoutes.mediaTransfers), icon: const Icon(Icons.history), label: const Text('Se overføringer')),
      ],
      if (_destination == _Destination.shared && _selected.isNotEmpty && _transfers != null)
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${_uploadCandidates.length} filer til opplasting · ${mediaSize(_uploadCandidates.fold<int>(0, (sum, file) => sum + file.bytes))}'),
          if (_duplicates.isNotEmpty) Text('${_duplicates.length} allerede lastet opp – utelatt'),
        ]))),
      if (_busy) const MediaWorkspaceNotice('Klargjør overføringer …'),
      FilledButton.icon(onPressed: _canUpload ? _startUpload : null, icon: const Icon(Icons.upload),
        label: Text(_transfers != null && _selected.isNotEmpty ? (_uploadCandidates.isEmpty ? 'Ingen nye filer' : 'Last opp ${_uploadCandidates.length} ${_uploadCandidates.length == 1 ? 'fil' : 'filer'}') : 'Start opplasting')),
      if (_destination == _Destination.privateCloud) const MediaWorkspaceNotice('Privat skyopplasting kommer i en senere versjon.')
      else const MediaWorkspaceNotice('GoVia lagrer køen lokalt og fortsetter opplastingen automatisk så langt Android tillater det.'),
      ],
    ]);
  }

  Widget _sourceButton(IconData icon, String label, VoidCallback action) => OutlinedButton(
    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    onPressed: _locked ? null : action,
    child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 28), const SizedBox(height: 8), Text(label)]),
  );

  Widget _destinationChoice(_Destination value, IconData icon, String label) => ChoiceChip(
    key: ValueKey(value.name), avatar: Icon(icon, size: 18), label: Text(label),
    selected: _destination == value,
    onSelected: _locked ? null : (selected) {
      if (!selected) return;
      setState(() { _destination = value; _resetDuplicates(); });
      unawaited(_refreshDuplicates());
    },
  );

  Widget _sharedOptions() => Card(child: Padding(
    padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_loadingTrips) const LinearProgressIndicator() else if (_tripError) ...[
        const MediaWorkspaceNotice('Kunne ikke hente turer. Kontroller nettverket.'),
        OutlinedButton(onPressed: _locked ? null : _loadTrips, child: const Text('Prøv igjen')),
      ] else if (_trips.isEmpty) const MediaWorkspaceNotice('Ingen turer tilgjengelig.') else
        DropdownButtonFormField<String>(
          key: ValueKey('trip-$_tripId-$_tripRequest'),
          initialValue: _tripId, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Tur', prefixIcon: Icon(Icons.route_outlined)),
          hint: const Text('Velg tur'),
          items: [for (final trip in _trips) DropdownMenuItem(value: trip.id, child: Text(trip.name, overflow: TextOverflow.ellipsis))],
          onChanged: _locked ? null : _selectTrip,
        ),
      if (_tripId != null) ...[
        const SizedBox(height: 12),
        if (_loadingStages) const LinearProgressIndicator() else if (_stageError) ...[
          const MediaWorkspaceNotice('Kunne ikke hente etapper.'),
          OutlinedButton(onPressed: _locked ? null : () => _selectTrip(_tripId), child: const Text('Prøv igjen')),
        ] else DropdownButtonFormField<String>(
          key: ValueKey('stage-$_tripId-$_stageId-$_stageRequest'),
          initialValue: _stageId ?? '', isExpanded: true,
          decoration: const InputDecoration(labelText: 'Etappe (valgfritt)', prefixIcon: Icon(Icons.place_outlined)),
          items: [const DropdownMenuItem(value: '', child: Text('Hele turen')),
            for (final stage in _stages) DropdownMenuItem(value: stage.id, child: Text(stage.name.trim().isEmpty ? 'Etappe ${stage.order + 1}' : stage.name, overflow: TextOverflow.ellipsis))],
          onChanged: _locked ? null : (value) => setState(() { _stageId = value == '' ? null : value; _missingContext = false; }),
        ),
      ],
      if (_missingContext) const MediaWorkspaceNotice('Turen eller etappen kunne ikke forhåndsvelges. Velg riktig tur og etappe.'),
    ]),
  ));
}
