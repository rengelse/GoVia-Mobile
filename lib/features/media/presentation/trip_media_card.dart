import 'package:flutter/material.dart';

import '../../../app/app_routes.dart';
import '../../../app/app_scope.dart';
import '../../../domain/models.dart';
import '../data/media_gallery.dart';
import '../data/shared_media_api.dart';
import 'media_upload_screen.dart';

/// Small live registry summary, not a count reconstructed from upload history.
class TripMediaCard extends StatefulWidget {
  const TripMediaCard({super.key, required this.trip});
  final Trip trip;

  @override
  State<TripMediaCard> createState() => _TripMediaCardState();
}

class _TripMediaCardState extends State<TripMediaCard> {
  String? _owner;
  int? _session;
  int _generation = 0;
  bool _loading = false, _error = false;
  GalleryPage? _page;
  Map<String, Uri> _thumbs = {};
  MediaGallery? _gallery;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final owner = state.auth.user?.id;
    final session = state.mediaWorkspaceSessionGeneration;
    if (_owner == owner && _session == session) { return; }
    _gallery?.api.abort();
    _gallery = null;
    _generation++;
    _clear();
    _owner = owner;
    _session = session;
    if (owner == null || widget.trip.localOnly) { return; }
    bool current() => mounted && state.auth.signedIn && state.auth.user?.id == owner && state.mediaWorkspaceSessionGeneration == session;
    _gallery = MediaGallery(owner: owner, isCurrent: current, api: SharedMediaApi(isCurrent: current,
      token: (refresh) => state.auth.mediaAccessToken(owner, refresh: refresh)));
    _load();
  }

  void _clear() {
    for (final uri in _thumbs.values) { NetworkImage(uri.toString()).evict(); }
    _thumbs = {};
    _page = null;
    _loading = false;
    _error = false;
  }

  Future<void> _load() async {
    final gallery = _gallery;
    if (gallery == null || !gallery.isCurrent() || widget.trip.localOnly) { return; }
    final generation = ++_generation;
    bool current() => mounted && generation == _generation && gallery.isCurrent();
    setState(() { _clear(); _loading = true; });
    try {
      final page = await gallery.page(own: false, trip: widget.trip.id, limit: 3);
      if (!current()) { return; }
      setState(() => _page = page);
      try {
        final thumbs = await gallery.thumbnails(page.assets);
        if (current()) { setState(() => _thumbs = thumbs); }
      } catch (_) { /* optional previews */ }
    } catch (_) {
      if (current()) { setState(() => _error = true); }
    } finally {
      if (current()) { setState(() => _loading = false); }
    }
  }

  Future<void> _open() async {
    await Navigator.pushNamed(context, AppRoutes.mediaUpload, arguments: MediaUploadArgs(tripId: widget.trip.id, showGallery: true));
    if (mounted) { await _load(); }
  }

  @override
  void dispose() { _generation++; _gallery?.api.abort(); _clear(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final colors = Theme.of(context).colorScheme;
    final summary = widget.trip.localOnly ? 'Synkroniser turen for å se delte medier' :
      page != null ? '${page.photos} bilder · ${page.videos} videoer' :
      _loading ? 'Henter turmedier …' : _error ? 'Medieoversikten er ikke tilgjengelig nå' : 'Se bilder og videoer delt med turen';
    return Card(child: Column(children: [
      ListTile(leading: Icon(Icons.photo_library_outlined, color: colors.primary), title: const Text('Turmedier'),
        subtitle: Text(summary), trailing: const Icon(Icons.chevron_right), onTap: widget.trip.localOnly ? null : _open),
      if (page != null && page.assets.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 14), child: Row(children: [
        for (var index = 0; index < page.assets.length; index++) ...[
          if (index > 0) const SizedBox(width: 8),
          Expanded(child: AspectRatio(aspectRatio: 4 / 3, child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Material(
            color: colors.surfaceContainerHighest, child: InkWell(onTap: _open, child: Stack(fit: StackFit.expand, children: [
              if (_thumbs[page.assets[index].id] case final uri?) Image.network(uri.toString(), fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Center(child: Icon(page.assets[index].video ? Icons.movie_outlined : Icons.image_outlined)))
              else Center(child: Icon(page.assets[index].video ? Icons.movie_outlined : Icons.image_outlined)),
              if (index == 2 && page.total > 3) ColoredBox(color: Colors.black54, child: Center(child: Text('+${page.total - 2}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 20))))
              else if (page.assets[index].video) const Positioned(left: 4, bottom: 4, child: Icon(Icons.play_circle_filled, color: Colors.white)),
            ])),
          )))),
        ],
      ])),
    ]));
  }
}
