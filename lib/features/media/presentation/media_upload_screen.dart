import 'dart:async';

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

  @override
  void dispose() { _gallery?.api.abort(); _transfers?.dispose(); super.dispose(); }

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
      _transfers?.pause();
      _gallery?.api.abort();
      return const MediaWorkspaceLayout(title: 'Last opp medier', children: [
        MediaWorkspaceNotice('Logg inn og åpne medieopplasting på nytt.'),
      ]);
    }
    final owner = _owner!;
    bool sessionCurrent() => mounted && !_invalidated && state.auth.signedIn && state.auth.user?.id == owner &&
        state.mediaWorkspaceSessionGeneration == _generation;
    _transfers ??= SharedMediaTransfers(owner: owner, isCurrent: sessionCurrent,
      api: SharedMediaApi(isCurrent: sessionCurrent, token: (refresh) => state.auth.mediaAccessToken(owner, refresh: refresh)),
      networkAllowed: (wifiOnly) async {
        final results = await Connectivity().checkConnectivity();
        return wifiOnly ? results.contains(ConnectivityResult.wifi) : results.any((r) => r != ConnectivityResult.none);
      });
    _gallery ??= MediaGallery(owner: owner, isCurrent: sessionCurrent,
      api: SharedMediaApi(isCurrent: sessionCurrent, token: (refresh) => state.auth.mediaAccessToken(owner, refresh: refresh)));
    return MediaUploadScreen(
      gallery: _gallery,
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
  const MediaUploadScreen({super.key, required this.loadTrips, required this.loadStages, this.args = const MediaUploadArgs(), this.selectionSource, this.isCurrent, this.transfers, this.gallery, this.participants});
  final MediaGallery? gallery;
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

  SharedMediaTransfers? get _transfers => widget.transfers;
  bool get _busy => _transfers?.busy == true;
  StreamSubscription<List<ConnectivityResult>>? _networkChanges;
  bool get _locked => _selecting || _busy;
  bool get _canUpload => _current && !_locked && _transfers?.loaded == true &&
      _destination == _Destination.shared && _selected.isNotEmpty && _tripId != null &&
      !_loadingTrips && !_tripError && !_loadingStages && !_stageError && !_missingContext;

  Future<void> _startUpload() async {
    if (!_canUpload) return;
    final trip = _trips.firstWhere((t) => t.id == _tripId);
    final files = List<SelectedMedia>.of(_selected);
    setState(() => _preview = null);
    final accepted = await _transfers!.start(files, tripId: trip.id, tripName: trip.name,
      stageId: _stageId, wifiOnly: _wifiOnly);
    if (_current && accepted) setState(() { _selected.clear(); _selectionNotice = null; });
  }

  void _transferChanged() { if (_current) setState(() {}); }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _transfers?.setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_networkChanges?.cancel());
    _transfers?.removeListener(_transferChanged);
    _transfers?.pause();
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
      if (_current) setState(() => _selecting = false);
    }
  }

  void _remove(SelectedMedia media) {
    if (!_current || _locked) return;
    setState(() {
      _selected.remove(media);
      if (_preview == media) _preview = null;
    });
  }

  void _openWorkspace(String route) {
    if (!_current || _selecting || (_busy && route != AppRoutes.mediaTransfers)) return;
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
      unawaited(transfers.load());
      _networkChanges = Connectivity().onConnectivityChanged.listen((results) {
        transfers.networkChanged(connected: results.any((r) => r != ConnectivityResult.none),
          wifi: results.contains(ConnectivityResult.wifi));
      }, onError: (Object _) {
        transfers.networkChanged(connected: false, wifi: false);
      });
    }
  }

  Future<void> _loadTrips() async {
    final request = ++_tripRequest;
    ++_stageRequest;
    setState(() {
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
        Expanded(child: Semantics(selected: _tab == index, child: TextButton(onPressed: _selecting ? null : () => setState(() { _tab = index; _preview = null; }),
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
    return MediaWorkspaceLayout(title: gallery == null ? 'Last opp medier' : 'Medier', header: tabs, actions: [
      IconButton(tooltip: 'Overføringer', icon: const Icon(Icons.history),
        onPressed: _selecting ? null : () => _openWorkspace(AppRoutes.mediaTransfers)),
    ], children: [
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
          TextButton(onPressed: _locked || _selected.isEmpty ? null : () => setState(() { _selected.clear(); _preview = null; _selectionNotice = null; }), child: const Text('Fjern alle')),
        ]),
        if (_selecting) const LinearProgressIndicator(),
        if (_selectionNotice?.isNotEmpty == true) MediaWorkspaceNotice(_selectionNotice!),
        if (_selected.isNotEmpty) ...[
          LayoutBuilder(builder: (context, constraints) => SizedBox(height: 126, child: ListView.separated(
            scrollDirection: Axis.horizontal, itemCount: _selected.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final media = _selected[index];
              return SizedBox(width: ((constraints.maxWidth - 16) / 3).clamp(76.0, 140.0).toDouble(), child: SelectedMediaTile(
                key: ValueKey(media.path), media: media, source: _selectionSource,
                onPreview: _locked ? null : () => setState(() => _preview = media), onRemove: _locked ? null : () => _remove(media),
              ));
            },
          ))),
          if (_preview != null) ...[
            const Divider(),
            SelectedMediaPreview(key: ValueKey(_preview!.path), media: _preview!, onClose: () => setState(() => _preview = null)),
          ],
        ] else if (!_selecting) const MediaWorkspaceNotice('Velg bilder og videoer fra telefonen.'),
      ]))),
      const SizedBox(height: 18),
      const SectionTitle('Lagringssted'),
      _destinationCard(context, _Destination.privateCloud, Icons.cloud_outlined, 'Privat skylagring', 'Kun tilgjengelig for deg'),
      const SizedBox(height: 10),
      _destinationCard(context, _Destination.shared, Icons.group_outlined, 'Del med tur', 'GoVias felleslagring'),
      const SizedBox(height: 12),
      if (_destination == _Destination.shared) _sharedOptions() else Card(child: Padding(
        padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.cloud_outlined), title: Text('Personlig skykonto'), subtitle: Text('Ingen konto tilgjengelig')),
          const Divider(),
          const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.folder_outlined), title: Text('Målmappe'), subtitle: Text('Velges etter tilkobling')),
          OutlinedButton.icon(onPressed: _locked ? null : () => _openWorkspace(AppRoutes.mediaCloudAccounts), icon: const Icon(Icons.settings_outlined), label: const Text('Skykontoer')),
        ]),
      )),
      const SizedBox(height: 12),
      SwitchListTile(contentPadding: EdgeInsets.zero, secondary: Icon(Icons.wifi, color: colors.primary),
        title: const Text('Last kun opp via Wi-Fi'), value: _wifiOnly, onChanged: _locked ? null : (value) => setState(() => _wifiOnly = value)),
      const SizedBox(height: 10),
      if (_destination == _Destination.shared && _transfers != null) ...[
        if (_transfers!.quotaKnown) Text(_transfers!.availableBytes == null ? 'Ingen fast kvotegrense rapportert' : 'Ledig lagring: ${mediaSize(_transfers!.availableBytes!)}'),
        if (!_busy) TextButton(onPressed: () => _transfers!.refreshQuota(_wifiOnly), child: const Text('Kontroller lagringskvote')),
        if (!_transfers!.loaded && !_busy) TextButton(onPressed: _transfers!.load, child: const Text('Last overføringer på nytt')),
        if (_transfers!.summary.total > 0) SharedQueueOverview(controller: _transfers!),
        if (_transfers!.active != null && _busy) SharedTransferTile(job: _transfers!.active!),
        if (_transfers!.message != null) MediaWorkspaceNotice(_transfers!.message!),
        if (_transfers!.jobs.isNotEmpty) OutlinedButton.icon(onPressed: () => _openWorkspace(AppRoutes.mediaTransfers), icon: const Icon(Icons.history), label: const Text('Se overføringer')),
      ],
      FilledButton.icon(onPressed: _canUpload ? _startUpload : null, icon: const Icon(Icons.upload), label: const Text('Start opplasting')),
      if (_destination == _Destination.privateCloud) const MediaWorkspaceNotice('Privat skyopplasting kommer i en senere versjon.')
      else const MediaWorkspaceNotice('Filene lagres i overføringskøen før opplasting. Køen kan fortsette i bakgrunnen så lenge systemet tillater det. Åpne Overføringer for å fortsette etter omstart.'),
    ]);
  }

  Widget _sourceButton(IconData icon, String label, VoidCallback action) => OutlinedButton(
    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    onPressed: _locked ? null : action,
    child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 28), const SizedBox(height: 8), Text(label)]),
  );

  Widget _destinationCard(BuildContext context, _Destination value, IconData icon, String title, String subtitle) {
    final colors = Theme.of(context).colorScheme;
    final selected = _destination == value;
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: selected ? colors.primary : Theme.of(context).dividerColor)),
      clipBehavior: Clip.antiAlias,
      child: Semantics(selected: selected, child: ListTile(
        key: ValueKey(value.name),
        leading: Icon(icon, color: colors.primary), title: Text(title), subtitle: Text(subtitle),
        trailing: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? colors.primary : colors.onSurfaceVariant),
        onTap: _locked ? null : () => setState(() => _destination = value),
      )),
    );
  }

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
