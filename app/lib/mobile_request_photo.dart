import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'api.dart';

/// Uses the same authorized photo list as Service Details, including the
/// client portal's approval and visibility rules.
class MobileRequestPhoto extends StatefulWidget {
  const MobileRequestPhoto({
    super.key,
    required this.api,
    required this.id,
    required this.fallback,
    this.revision,
  });
  final Api api;
  final String id;
  final Object? revision;
  final Widget fallback;
  @override
  State<MobileRequestPhoto> createState() => _MobileRequestPhotoState();
}

class _MobileRequestPhotoState extends State<MobileRequestPhoto> {
  late Future<Uint8List?> bytes = load();
  Future<Uint8List?> load() async {
    final api = widget.api;
    final photos = records(await api.get('complaints/${widget.id}'), 'photos');
    if (photos.isEmpty) return null;
    final photo = photos.firstWhere(
      (photo) => photo['stage'] == 'Before',
      orElse: () => photos.first,
    );
    return api.photo(photo['id'] as String);
  }

  @override
  void didUpdateWidget(MobileRequestPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id ||
        oldWidget.api != widget.api ||
        oldWidget.revision != widget.revision) {
      bytes = load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    key: ObjectKey(bytes),
    future: bytes,
    builder: (_, state) => state.hasData
        ? Image.memory(
            state.data!,
            fit: BoxFit.cover,
            cacheWidth: 180,
            semanticLabel: 'Service request photo',
            errorBuilder: (_, _, _) => widget.fallback,
          )
        : widget.fallback,
  );
}
