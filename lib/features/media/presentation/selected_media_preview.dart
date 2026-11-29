import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../data/media_selection.dart';

class SelectedMediaTile extends StatefulWidget {
  const SelectedMediaTile({super.key, required this.media, required this.source, required this.onPreview, required this.onRemove, this.duplicate = false});
  final SelectedMedia media;
  final MediaSelectionSource source;
  final VoidCallback? onPreview;
  final VoidCallback? onRemove;
  final bool duplicate;

  @override
  State<SelectedMediaTile> createState() => _SelectedMediaTileState();
}

class _SelectedMediaTileState extends State<SelectedMediaTile> {
  Future<Uint8List?>? _thumbnail;

  @override
  void initState() {
    super.initState();
    if (widget.media.isVideo) _thumbnail = widget.source.thumbnail(widget.media.path);
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final colors = Theme.of(context).colorScheme;
    return Row(children: [
      SizedBox(width: 56, height: 56, child: Material(color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10), clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: widget.onPreview, child: media.isVideo
          ? FutureBuilder<Uint8List?>(future: _thumbnail, builder: (context, snapshot) => snapshot.data == null
            ? const Center(child: Icon(Icons.movie_outlined, size: 26))
            : Image.memory(snapshot.data!, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.movie_outlined)))
          : Image.file(File(media.path), fit: BoxFit.cover, cacheWidth: 120,
              errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined))))),
      ),
      const SizedBox(width: 10),
      Expanded(child: InkWell(onTap: widget.onPreview, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(media.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium),
        Text(widget.duplicate ? 'Allerede lastet opp' : mediaSize(media.bytes),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: widget.duplicate ? colors.primary : colors.onSurfaceVariant)),
      ]))),
      IconButton(tooltip: 'Fjern ${media.name}', onPressed: widget.onRemove,
        icon: Icon(widget.duplicate ? Icons.check_circle_outline : Icons.close, color: widget.duplicate ? colors.primary : colors.onSurfaceVariant)),
    ]);

  }
}

/// Inline preview, so it is removed together with the account-bound workspace.
class SelectedMediaPreview extends StatelessWidget {
  const SelectedMediaPreview({super.key, required this.media, required this.onClose});
  final SelectedMedia media;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [Expanded(child: Text(media.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
      IconButton(tooltip: 'Lukk forhåndsvisning', onPressed: onClose, icon: const Icon(Icons.close))]),
    Text(mediaSize(media.bytes)),
    const SizedBox(height: 8),
    if (media.isVideo) _VideoPreview(key: ValueKey(media.path), path: media.path) else
      SizedBox(height: 240, child: Image.file(File(media.path), fit: BoxFit.contain, cacheWidth: 1200,
        errorBuilder: (_, _, _) => const Center(child: Text('Kan ikke forhåndsvise bildet.')))),
  ]);
}

class _VideoPreview extends StatefulWidget {
  const _VideoPreview({super.key, required this.path});
  final String path;

  @override
  State<_VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<_VideoPreview> {
  late final VideoPlayerController _controller;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.path), videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      await _controller.initialize();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _error = true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error) return const Text('Kan ikke spille av videoen på denne enheten. Originalfilen er fortsatt valgt.');
    if (!_controller.value.isInitialized) return const SizedBox(height: 100, child: Center(child: CircularProgressIndicator()));
    return ValueListenableBuilder<VideoPlayerValue>(valueListenable: _controller, builder: (context, value, _) {
      if (value.hasError) return const Text('Kan ikke spille av videoen på denne enheten.');
      return Column(children: [
        SizedBox(height: 240, child: Center(child: AspectRatio(aspectRatio: value.aspectRatio, child: VideoPlayer(_controller)))),
        VideoProgressIndicator(_controller, allowScrubbing: true),
        IconButton(tooltip: value.isPlaying ? 'Sett video på pause' : 'Spill av video',
          onPressed: () async {
            try {
              if (value.isPlaying) { await _controller.pause(); } else {
                if (value.position >= value.duration) await _controller.seekTo(Duration.zero);
                if (mounted) await _controller.play();
              }
            } catch (_) {
              if (mounted) setState(() => _error = true);
            }
          }, icon: Icon(value.isPlaying ? Icons.pause_circle_outline : Icons.play_circle_outline, size: 36)),
      ]);
    });
  }
}
