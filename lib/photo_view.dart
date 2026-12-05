import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'models.dart';

class PhotoView extends StatefulWidget {
  final Library library;
  final Photo photo;
  final BoxFit fit;
  final int? cacheWidth;
  const PhotoView({
    super.key,
    required this.library,
    required this.photo,
    this.fit = BoxFit.contain,
    this.cacheWidth,
  });
  @override
  State<PhotoView> createState() => _PhotoViewState();
}

class _PhotoViewState extends State<PhotoView> {
  late Future<Uint8List> bytes;
  @override
  void initState() {
    super.initState();
    bytes = widget.library.readPhoto(widget.photo);
  }

  @override
  void didUpdateWidget(covariant PhotoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photo.id != widget.photo.id ||
        oldWidget.library != widget.library) {
      bytes = widget.library.readPhoto(widget.photo);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: bytes,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('Photo unavailable'));
      }
      if (!snapshot.hasData) {
        return const Center(child: Icon(Icons.photo_outlined));
      }
      return Image.memory(
        snapshot.data!,
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        errorBuilder: (_, _, _) =>
            const Center(child: Text('Photo unavailable')),
      );
    },
  );
}
