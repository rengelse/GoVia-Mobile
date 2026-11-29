import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../domain/models.dart';
import '../../../core/network/api_client.dart';
import '../data/media_gallery.dart';
import '../data/media_selection.dart';
import 'media_workspace_layout.dart';

class MediaGalleryView extends StatefulWidget {
  const MediaGalleryView({super.key, required this.gallery, required this.own,
    required this.loadTrips, required this.loadStages, required this.participants,
    this.initialTrip, this.initialStage});
  final MediaGallery gallery;
  final bool own;
  final String? initialTrip, initialStage;
  final Future<List<Trip>> Function() loadTrips;
  final Future<List<Stage>> Function(String) loadStages;
  final List<Participant> Function(String) participants;

  @override
  State<MediaGalleryView> createState() => _MediaGalleryViewState();
}

class _MediaGalleryViewState extends State<MediaGalleryView> {
  List<Trip> _trips = [];
  List<Stage> _stages = [];
  String? _trip, _stage;
  String _filter = 'all';
  late bool _grid = !widget.own;
  bool _loadingTrips = true, _loading = false, _action = false, _tripError = false, _stageError = false;
  String? _error, _notice;
  int _generation = 0, _offset = 0, _total = 0, _photos = 0, _videos = 0;
  bool _loaded = false;
  final List<GalleryAsset> _assets = [];
  final Map<String, Uri> _thumbs = {};
  GalleryAsset? _preview;
  bool get _current => mounted && widget.gallery.isCurrent();
  bool _valid(int generation) => _current && generation == _generation;

  @override
  void initState() { super.initState(); _loadTrips(); }

  @override
  void dispose() { _generation++; _evictThumbs(); super.dispose(); }

  void _evictThumbs() {
    for (final uri in _thumbs.values) { NetworkImage(uri.toString()).evict(); }
    _thumbs.clear();
  }

  void _reset() {
    _generation++;
    _loading = false;
    _loaded = false;
    _offset = 0;
    _total = 0;
    _photos = 0;
    _videos = 0;
    _assets.clear();
    _evictThumbs();
    _preview = null;
    _error = null;
    _notice = null;
  }

  Future<void> _loadTrips() async {
    if (!_current) { return; }
    setState(() { _reset(); _loadingTrips = true; _tripError = false; _stageError = false; _trip = null; _stage = null; _stages = []; });
    final generation = _generation;
    try {
      final rows = await widget.loadTrips();
      if (!_valid(generation)) { return; }
      final ids = <String>{};
      setState(() { _trips = rows.where((t) => ids.add(t.id)).toList(); _loadingTrips = false; });
      final requested = widget.initialTrip;
      if (requested != null && _trips.any((t) => t.id == requested)) {
        await _selectTrip(requested, initialStage: widget.initialStage);
      } else if (widget.own) {
        await _loadPage();
      }
    } catch (_) {
      if (_valid(generation)) { setState(() { _loadingTrips = false; _tripError = true; _trips = []; }); }
    }
  }

  Future<void> _selectTrip(String? trip, {String? initialStage}) async {
    if (!_current || _action) { return; }
    setState(() { _reset(); _trip = trip; _stage = null; _stages = []; _stageError = false; _loading = trip != null; });
    final generation = _generation;
    if (trip != null) {
      try {
        final stages = await widget.loadStages(trip);
        if (!_valid(generation)) { return; }
        final ids = <String>{};
        setState(() {
          _stages = stages.where((s) => ids.add(s.id)).toList();
          _stage = _stages.any((s) => s.id == initialStage) ? initialStage : null;
          _loading = false;
        });
      } catch (_) {
        if (_valid(generation)) { setState(() { _loading = false; _stageError = true; }); }
        return;
      }
    }
    if (_valid(generation)) { await _loadPage(); }
  }

  Future<void> _reload({String? filter, String? stage, bool changeStage = false}) async {
    if (!_current || _action) { return; }
    setState(() { _reset(); if (filter != null) { _filter = filter; } if (changeStage) { _stage = stage; } });
    await _loadPage();
  }

  Future<void> _loadPage() async {
    if (!_current || _loading || _loadingTrips || _tripError || _stageError || (!widget.own && _trip == null)) { return; }
    final generation = _generation;
    setState(() { _loading = true; _error = null; });
    try {
      final page = await widget.gallery.page(own: widget.own, trip: _trip, stage: _stage, filter: _filter, offset: _offset);
      if (!_valid(generation)) { return; }
      final known = _assets.map((a) => a.id).toSet();
      setState(() {
        _assets.addAll(page.assets.where((a) => known.add(a.id)));
        _offset = page.nextOffset; _total = page.total; _photos = page.photos; _videos = page.videos; _loaded = true;
      });
      // Thumbnails are optional. A missing derivative never triggers a full original download.
      try {
        final thumbs = await widget.gallery.thumbnails(page.assets);
        if (_valid(generation)) { setState(() => _thumbs.addAll(thumbs)); }
      } catch (_) { /* registry remains usable without thumbnails */ }
    } catch (error) {
      if (_valid(generation)) {
        setState(() {
          if (error is ApiException && (error.statusCode == 401 || error.statusCode == 403)) { _reset(); }
          _error = 'Kunne ikke hente medier. Kontroller tilgang og nettverk.';
        });
      }
    } finally {
      if (_valid(generation)) { setState(() => _loading = false); }
    }
  }

  String _uploader(GalleryAsset asset) {
    if (asset.owner == widget.gallery.owner) { return 'Deg'; }
    for (final participant in widget.participants(asset.tripId ?? '')) {
      if (participant.id == asset.owner) { return participant.name; }
    }
    return 'GoVia-bruker (navn ikke tilgjengelig)';
  }

  String _location(GalleryAsset asset) {
    final parts = <String>[];
    for (final trip in _trips) {
      if (trip.id == asset.tripId) { parts.add(trip.name); break; }
    }
    for (final stage in _stages) {
      if (stage.id == asset.stageId) { parts.add(stage.name.isEmpty ? 'Etappe ${stage.order + 1}' : stage.name); break; }
    }
    return parts.isEmpty ? (asset.tripId == null ? 'GoVia serverlagring' : 'Delt med tur') : parts.join(' · ');
  }

  Future<void> _unshare(GalleryAsset asset) async {
    if (!_current || _action) { return; }
    final generation = _generation;
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Fjern deling?'), content: const Text('Mediet fjernes fra denne turen. Originalen slettes ikke.'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Avbryt')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Fjern deling'))],
    ));
    if (confirmed != true || !_valid(generation)) { return; }
    setState(() { _action = true; _notice = null; });
    try {
      await widget.gallery.unshare(asset);
      if (!_valid(generation)) { return; }
      setState(() => _action = false);
      await _reload();
      if (_current) { setState(() => _notice = 'Delingen er fjernet.'); }
    } catch (_) {
      if (_valid(generation)) { setState(() => _notice = 'Kunne ikke bekrefte at delingen er fjernet. Oppdater listen.'); }
    } finally {
      if (_current) { setState(() => _action = false); }
    }
  }

  Future<void> _download(GalleryAsset asset) async {
    if (!_current || _action) { return; }
    final generation = _generation;
    setState(() { _action = true; _notice = 'Laster ned originalfilen …'; });
    try {
      await widget.gallery.download(asset, () => _valid(generation));
      if (_valid(generation)) { setState(() => _notice = 'Originalfilen er lagret i telefonens GoVia-galleri.'); }
    } catch (_) {
      if (_valid(generation)) { setState(() => _notice = 'Kunne ikke lagre filen. Kontroller nettverk, tillatelser og ledig plass.'); }
    } finally {
      if (_valid(generation)) { setState(() => _action = false); }
    }
  }

  Widget _thumb(GalleryAsset asset) {
    final uri = _thumbs[asset.id];
    final fallback = Center(child: Icon(asset.video ? Icons.movie_outlined : Icons.image_outlined, size: 30));
    return ClipRRect(borderRadius: BorderRadius.circular(12), child: ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Stack(fit: StackFit.expand, children: [
        if (uri == null) fallback else Image.network(uri.toString(), fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
        if (asset.video) const Positioned(left: 4, bottom: 4, child: Icon(Icons.play_circle_filled, color: Colors.white)),
      ]),
    ));
  }

  String _dateLabel(GalleryAsset asset) {
    final date = asset.date?.toLocal();
    if (date == null) { return 'Ukjent dato'; }
    return MaterialLocalizations.of(context).formatMediumDate(date);
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
      Expanded(flex: 2, child: Text(value, textAlign: TextAlign.end)),
    ]),
  );

  Widget _stat(String label, int count) => Expanded(child: Column(children: [
    Text('$count', style: Theme.of(context).textTheme.titleLarge),
    Text(label, style: Theme.of(context).textTheme.bodySmall),
  ]));

  Widget _assetTile(GalleryAsset asset) => Card(child: ListTile(
    leading: SizedBox(width: 52, height: 52, child: _thumb(asset)),
    title: Text(asset.name, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text('${_location(asset)}\n${mediaSize(asset.bytes)}${widget.own ? '' : ' · ${_uploader(asset)}'}'),
    onTap: _action ? null : () => setState(() => _preview = asset),
    trailing: PopupMenuButton<String>(enabled: !_action, tooltip: 'Mediehandlinger',
      onSelected: (value) async {
        if (value == 'details') { setState(() => _preview = asset); }
        if (value == 'download') { await _download(asset); }
        if (value == 'unshare') { await _unshare(asset); }
      }, itemBuilder: (_) => [
        const PopupMenuItem(value: 'details', child: Text('Mediedetaljer')),
        const PopupMenuItem(value: 'download', child: Text('Lagre på telefonen')),
        if (asset.owner == widget.gallery.owner && asset.tripId != null)
          const PopupMenuItem(value: 'unshare', child: Text('Fjern egen deling')),
      ]),
  ));

  @override
  Widget build(BuildContext context) {
    if (!_current) { return const Center(child: Text('Åpne medier på nytt etter innlogging.')); }
    final asset = _preview;
    if (asset != null) {
      return ListView(key: const ValueKey('gallery-preview'), padding: const EdgeInsets.fromLTRB(18, 10, 18, 24), children: [
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _action ? null : () => setState(() => _preview = null), icon: const Icon(Icons.arrow_back), label: const Text('Tilbake til medier'))),
        GalleryPreview(key: ValueKey(asset.id), gallery: widget.gallery, asset: asset),
        const SizedBox(height: 16),
        Text(asset.name, style: Theme.of(context).textTheme.titleLarge),
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [
          _detail('Delt av', _uploader(asset)),
          _detail('Tur / etappe', _location(asset)),
          _detail('Opplastet', _dateLabel(asset)),
          _detail('Filstørrelse', mediaSize(asset.bytes)),
        ]))),
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: _action ? null : () => _download(asset), icon: const Icon(Icons.download_outlined), label: const Text('Lagre på telefonen')),
        if (asset.owner == widget.gallery.owner && asset.tripId != null) TextButton(onPressed: _action ? null : () => _unshare(asset), child: const Text('Fjern egen deling')),
        if (_action) const LinearProgressIndicator(),
        if (_notice != null) MediaWorkspaceNotice(_notice!),
      ]);
    }
    return ListView(key: const ValueKey('gallery-list'), padding: const EdgeInsets.fromLTRB(18, 10, 18, 24), children: [
      if (widget.own && _loaded) Card(child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
        _stat('Medier', _total), _stat('Bilder', _photos), _stat('Videoer', _videos),
      ]))),
      if (_loadingTrips) const LinearProgressIndicator() else if (_tripError) ...[
        const MediaWorkspaceNotice('Kunne ikke hente tilgjengelige turer.'),
        OutlinedButton(onPressed: _loadTrips, child: const Text('Prøv igjen')),
      ] else Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [
        DropdownButtonFormField<String>(key: ValueKey('gallery-trip-$_trip'), initialValue: _trip ?? '', isExpanded: true,
          decoration: const InputDecoration(labelText: 'Tur'),
          items: [DropdownMenuItem(value: '', child: Text(widget.own ? 'Alle turer' : 'Velg tur')),
            for (final trip in _trips) DropdownMenuItem(value: trip.id, child: Text(trip.name, overflow: TextOverflow.ellipsis))],
          onChanged: _action ? null : (value) => _selectTrip(value == '' ? null : value)),
        if (_trip != null) ...[
          const SizedBox(height: 12),
          if (_stageError) ...[
            const MediaWorkspaceNotice('Kunne ikke hente etapper.'),
            TextButton(onPressed: () => _selectTrip(_trip), child: const Text('Prøv igjen')),
          ] else DropdownButtonFormField<String>(key: ValueKey('gallery-stage-$_trip-$_stage'), initialValue: _stage ?? '', isExpanded: true,
            decoration: const InputDecoration(labelText: 'Etappe'),
            items: [const DropdownMenuItem(value: '', child: Text('Alle etapper')), const DropdownMenuItem(value: 'none', child: Text('Uten etappe')),
              for (final stage in _stages) DropdownMenuItem(value: stage.id, child: Text(stage.name.isEmpty ? 'Etappe ${stage.order + 1}' : stage.name, overflow: TextOverflow.ellipsis))],
            onChanged: _action || _loading ? null : (value) => _reload(stage: value == '' ? null : value, changeStage: true)),
        ],
      ]))),
      if (!_loadingTrips && !_tripError && !_stageError && (widget.own || _trip != null)) ...[
        Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final option in const [('all', 'Alle'), ('photos', 'Bilder'), ('videos', 'Videoer')])
            ChoiceChip(label: Text(option.$2), selected: _filter == option.$1,
              onSelected: _loading || _action ? null : (_) => _reload(filter: option.$1)),
          IconButton(tooltip: 'Oppdater medier', onPressed: _loading || _action ? null : () => _reload(), icon: const Icon(Icons.refresh)),
          IconButton(tooltip: _grid ? 'Listevisning' : 'Rutenettvisning', onPressed: () => setState(() => _grid = !_grid), icon: Icon(_grid ? Icons.view_list_outlined : Icons.grid_view_outlined)),
        ]),
        if (_loaded) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text('$_total medier · Viser ${_assets.length}')),
        if (_notice != null) MediaWorkspaceNotice(_notice!),
        if (_action || _loading) const LinearProgressIndicator(),
        if (_error != null) ...[MediaWorkspaceNotice(_error!), TextButton(onPressed: _loadPage, child: const Text('Prøv igjen'))],
        if (_loaded && _assets.isEmpty && !_loading) const MediaWorkspaceNotice('Ingen medier funnet.'),
        if (_grid) GridView.builder(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8),
          itemCount: _assets.length, itemBuilder: (context, index) {
            final asset = _assets[index];
            return Semantics(button: true, label: asset.name, child: InkWell(onTap: _action ? null : () => setState(() => _preview = asset), child: _thumb(asset)));
          }) else for (var index = 0; index < _assets.length; index++) ...[
            if (index == 0 || _dateLabel(_assets[index]) != _dateLabel(_assets[index - 1]))
              Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Text(_dateLabel(_assets[index]), style: Theme.of(context).textTheme.titleSmall)),
            _assetTile(_assets[index]),
          ],
        if (_loaded && _offset < _total && !_loading && _error == null) OutlinedButton(onPressed: _action ? null : _loadPage, child: const Text('Last flere medier')),
      ] else if (!_loadingTrips && !_tripError && !widget.own && _trip == null) const MediaWorkspaceNotice('Velg en tur for å se delte medier.'),
    ]);
  }
}

class GalleryPreview extends StatefulWidget {
  const GalleryPreview({super.key, required this.gallery, required this.asset});
  final MediaGallery gallery;
  final GalleryAsset asset;
  @override
  State<GalleryPreview> createState() => _GalleryPreviewState();
}

class _GalleryPreviewState extends State<GalleryPreview> {
  GalleryContent? _content;
  VideoPlayerController? _controller;
  bool _error = false;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final content = await widget.gallery.content(widget.asset);
      if (!mounted || !widget.gallery.isCurrent()) { return; }
      _content = content;
      if (widget.asset.video) {
        final controller = VideoPlayerController.networkUrl(content.uri, httpHeaders: content.headers,
          videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
        _controller = controller;
        await controller.initialize();
      }
      if (mounted && widget.gallery.isCurrent()) { setState(() {}); }
    } catch (_) { if (mounted) { setState(() => _error = true); } }
  }
  @override
  void dispose() {
    _controller?.dispose();
    final content = _content;
    if (content != null && !widget.asset.video) { ResizeImage.resizeIfNeeded(1600, null, NetworkImage(content.uri.toString(), headers: content.headers)).evict(); }
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    if (!widget.gallery.isCurrent()) { return const SizedBox.shrink(); }
    if (_error) { return const MediaWorkspaceNotice('Mediet kan ikke forhåndsvises. Åpne det på nytt for å forsøke igjen.'); }
    final content = _content;
    if (content == null) { return const LinearProgressIndicator(); }
    if (!widget.asset.video) { return SizedBox(height: 280, child: Image.network(content.uri.toString(), headers: content.headers, cacheWidth: 1600, fit: BoxFit.contain,
      errorBuilder: (_, _, _) => const Center(child: Text('Kan ikke vise bildet.')))); }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) { return const LinearProgressIndicator(); }
    return ValueListenableBuilder<VideoPlayerValue>(valueListenable: controller, builder: (context, value, _) {
      if (value.hasError) { return const Text('Kan ikke spille av videoen.'); }
      return Column(children: [SizedBox(height: 240, child: Center(child: AspectRatio(aspectRatio: value.aspectRatio, child: VideoPlayer(controller)))),
        VideoProgressIndicator(controller, allowScrubbing: true),
        IconButton(tooltip: value.isPlaying ? 'Pause' : 'Spill av', icon: Icon(value.isPlaying ? Icons.pause_circle_outline : Icons.play_circle_outline),
          onPressed: () async {
            try {
              if (value.isPlaying) { await controller.pause(); } else {
                if (value.position >= value.duration) { await controller.seekTo(Duration.zero); }
                if (mounted && widget.gallery.isCurrent()) { await controller.play(); }
              }
            } catch (_) { if (mounted) { setState(() => _error = true); } }
          })]);
    });
  }
}
