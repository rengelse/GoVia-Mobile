import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

/// A local draft reference only. Never delete the source when deselecting it.
class SelectedMedia {
  const SelectedMedia({required this.path, required this.name, required this.bytes, required this.isVideo});
  final String path;
  final String name;
  final int bytes;
  final bool isVideo;

  static Future<SelectedMedia> fromFile(XFile file, {bool? video}) async {
    final mime = file.mimeType?.toLowerCase() ?? '';
    final name = file.name;
    final ext = name.split('.').last.toLowerCase();
    const images = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic', 'heif', 'bmp', 'tif', 'tiff', 'avif', 'dng'};
    const videos = {'mp4', 'mov', 'm4v', 'webm', 'mkv', '3gp', '3gpp', 'avi', 'mpeg', 'mpg', 'mts', 'm2ts'};
    final bool isVideo;
    if (video != null) {
      isVideo = video;
    } else if (mime.startsWith('video/') || videos.contains(ext)) {
      isVideo = true;
    } else if (mime.startsWith('image/') || images.contains(ext)) {
      isVideo = false;
    } else {
      throw const FormatException('Ukjent medietype');
    }
    final bytes = await file.length();
    if (bytes <= 0) throw const FormatException('Tom fil');
    return SelectedMedia(path: file.path, name: name, bytes: bytes, isVideo: isVideo);
  }
}

String mediaSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KiB', 'MiB', 'GiB', 'TiB'];
  var size = bytes / 1024;
  var unit = 0;
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024;
    unit++;
  }
  return '${size.toStringAsFixed(1).replaceAll('.', ',')} ${units[unit]}';
}

abstract class MediaSelectionSource {
  Future<List<XFile>> gallery();
  Future<XFile?> camera({required bool video});
  Future<Uint8List?> thumbnail(String path);
}

class DeviceMediaSelectionSource implements MediaSelectionSource {
  DeviceMediaSelectionSource({ImagePicker? picker}) : _picker = picker ?? ImagePicker();
  final ImagePicker _picker;
  static const _channel = MethodChannel('no.govia.mobile/media_selection');

  @override
  Future<List<XFile>> gallery() => _picker.pickMultipleMedia();

  @override
  Future<XFile?> camera({required bool video}) async {
    if (Platform.isAndroid) {
      final legacy = await _channel.invokeMethod<bool>('needsLegacyStorage') ?? false;
      if (legacy && !(await Permission.storage.request()).isGranted) {
        throw const MediaSelectionException('Tillat lagring for å bevare kameraopptaket i galleriet.');
      }
    }
    final file = video
        ? await _picker.pickVideo(source: ImageSource.camera)
        : await _picker.pickImage(source: ImageSource.camera);
    if (file != null && Platform.isAndroid) {
      // Save an unchanged copy to the device gallery before exposing the draft.
      // The picker cache itself is not durable. No GoVia account or server is involved.
      try {
        await _channel.invokeMethod<void>('saveCapture', {'path': file.path, 'video': video, 'name': file.name});
      } catch (_) {
        // Preserve the picker file and expose it; do not silently claim it was saved.
        throw MediaCaptureSaveException(file, video: video);
      }
    }
    return file;
  }

  @override
  Future<Uint8List?> thumbnail(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('videoThumbnail', {'path': path});
    } catch (_) {
      return null;
    }
  }
}

class MediaSelectionException implements Exception {
  const MediaSelectionException(this.message);
  final String message;
}

class MediaCaptureSaveException implements Exception {
  const MediaCaptureSaveException(this.file, {required this.video});
  final XFile file;
  final bool video;
}
