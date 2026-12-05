import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'frame_bridge.dart';
import 'frame_page.dart';
import 'image_editor.dart';
import 'library.dart';
import 'models.dart';
import 'photo_view.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
  runApp(const StudioApp());
}

class StudioApp extends StatelessWidget {
  final Library? initialLibrary;
  final FrameBridge? frameBridge;
  final ImageRenderer? renderer;
  const StudioApp({
    super.key,
    this.initialLibrary,
    this.frameBridge,
    this.renderer,
  });
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Bigme Studio',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      fontFamily: 'StudioSans',
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff176957),
        surface: Colors.white,
      ),
      scaffoldBackgroundColor: const Color(0xfff3f5f5),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: 'StudioSans',
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: Color(0xff20342e),
        ),
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xffdde5e2)),
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: Color(0xffbdcbc6)),
        ),
      ),
    ),
    home: StudioHome(
      initialLibrary: initialLibrary,
      frameBridge: frameBridge,
      renderer: renderer,
    ),
  );
}

class StudioHome extends StatefulWidget {
  final Library? initialLibrary;
  final FrameBridge? frameBridge;
  final ImageRenderer? renderer;
  const StudioHome({
    super.key,
    this.initialLibrary,
    this.frameBridge,
    this.renderer,
  });
  @override
  State<StudioHome> createState() => _StudioHomeState();
}

class _StudioHomeState extends State<StudioHome> {
  late final FrameBridge bridge = widget.frameBridge ?? FrameBridge();
  Library? library;
  String? startupError;
  bool busy = false;
  String activity = '', search = '';
  int page = 0, frameRevision = 0;
  @override
  void initState() {
    super.initState();
    if (widget.initialLibrary != null) {
      _attach(widget.initialLibrary!);
    } else {
      _load();
    }
  }

  void _attach(Library value) {
    library = value;
    value.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final value = await Library.open();
      if (!mounted) return;
      setState(() => _attach(value));
    } catch (e) {
      if (mounted) setState(() => startupError = '$e');
    }
  }

  @override
  void dispose() {
    library?.removeListener(_changed);
    if (widget.frameBridge == null) bridge.close();
    super.dispose();
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _work(String label, Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      activity = label;
    });
    try {
      await task();
    } catch (e) {
      _message('$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _import() async {
    Photo? first;
    await _work('Adding your photo...', () async {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'tif', 'tiff'],
      );
      for (final file in picked) {
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in file.readAsByteStream()) {
          if (bytes.length + chunk.length > 40 * 1024 * 1024) {
            throw const FormatException('Choose a photo smaller than 40 MB.');
          }
          bytes.add(chunk);
        }
        final photo = await library!.importBytes(bytes.takeBytes(), file.name);
        first ??= photo;
      }
    });
    if (first != null && mounted) await _open(first!);
  }

  Future<void> _open(Photo photo) async {
    Uint8List? bytes;
    var source = photo;
    // Reopen a generated copy from its original and recipe, avoiding a second
    // dither pass. Older copies can recover a unique filename-matched original.
    if (photo.sourceId != null) {
      source =
          library!.photos.where((v) => v.id == photo.sourceId).firstOrNull ??
          photo;
    } else {
      final stem = p.basenameWithoutExtension(photo.name);
      final base = stem.replaceFirst(RegExp(r'_postprocessed_\d+$'), '');
      if (base != stem) {
        final originals = library!.photos
            .where(
              (v) =>
                  v.id != photo.id &&
                  p.basenameWithoutExtension(v.name) == base,
            )
            .toList();
        if (originals.length == 1) source = originals.single;
      }
    }
    await _work('Opening your photo...', () async {
      bytes = await library!.readPhoto(source);
    });
    if (bytes == null || !mounted) return;
    final result = await Navigator.of(context).push<FrameTransferResult>(
      MaterialPageRoute(
        builder: (_) => ImageEditor(
          library: library!,
          bytes: bytes!,
          name: source.name,
          sourcePhoto: source,
          initialSettings: source.id != photo.id ? photo.recipe : null,
          frameBridge: bridge,
          renderer: widget.renderer,
        ),
      ),
    );
    if (mounted) {
      setState(() {
        frameRevision++;
        if (result != null) page = 1;
      });
    }
  }

  Future<void> _remove(Photo photo) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this local copy?'),
        content: Text(
          '${photo.name}\n\nPhotos on the F13 are managed separately in Frame library.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _work('Removing local copy...', () => library!.remove(photo));
    }
  }

  Widget _photos() {
    final photos = library!.photos
        .where((v) => v.name.toLowerCase().contains(search.toLowerCase()))
        .toList();
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 24,
            runSpacing: 16,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Your photos',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Import here. Edit if you like. Send when you’re ready.',
                  ),
                ],
              ),
              FilledButton.icon(
                onPressed: busy ? null : _import,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Import photo'),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Text(
            'ON THIS BROWSER',
            style: TextStyle(
              fontSize: 11,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w600,
              color: Color(0xff526860),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Find a photo',
            ),
            onChanged: (v) => setState(() => search = v),
          ),
          const SizedBox(height: 12),
          Text(
            '${library!.photos.length} photos · Importing does not send anything to your frame. Open a photo to edit or send it.',
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: photos.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 56,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Start with a photo',
                          style: TextStyle(fontSize: 24),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'JPEG, PNG, WebP, BMP or TIFF. Originals are kept.',
                        ),
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: busy ? null : _import,
                          child: const Text('Import photo'),
                        ),
                      ],
                    ),
                  )
                : GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 270,
                          mainAxisExtent: 275,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 16,
                        ),
                    itemCount: photos.length,
                    itemBuilder: (context, index) {
                      final photo = photos[index];
                      final sourceName = library!.photos
                          .where((v) => v.id == photo.sourceId)
                          .firstOrNull
                          ?.name;
                      final kind = photo.recipe?.quantize == false
                          ? 'Edited copy'
                          : photo.recipe != null ||
                                photo.name.contains('_postprocessed')
                          ? 'F13 copy'
                          : 'Original';
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            Expanded(
                              child: InkWell(
                                key: ValueKey('photo-${photo.id}'),
                                onTap: busy ? null : () => _open(photo),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: PhotoView(
                                    library: library!,
                                    photo: photo,
                                    fit: BoxFit.cover,
                                    cacheWidth: 400,
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(
                              height: 92,
                              child: ListTile(
                                title: Tooltip(
                                  message: photo.name,
                                  child: Text(
                                    sourceName ?? photo.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                subtitle: Text(
                                  '$kind · Open photo',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onTap: busy ? null : () => _open(photo),
                                trailing: PopupMenuButton<String>(
                                  tooltip: 'Photo options',
                                  onSelected: (_) => _remove(photo),
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'remove',
                                      child: Text('Remove local copy'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (library == null) {
      return Scaffold(
        body: Center(
          child: startupError == null
              ? const CircularProgressIndicator()
              : Text('Could not open your photos. $startupError'),
        ),
      );
    }
    final wide = MediaQuery.sizeOf(context).width >= 850;
    final content = IndexedStack(
      index: page,
      children: [
        _photos(),
        FramePage(
          key: ValueKey(frameRevision),
          library: library!,
          bridge: bridge,
          renderer: widget.renderer,
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Bigme Studio')),
      body: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          if (busy)
            Padding(padding: const EdgeInsets.all(8), child: Text(activity)),
          Expanded(
            child: Row(
              children: [
                if (wide)
                  NavigationRail(
                    selectedIndex: page,
                    onDestinationSelected: busy
                        ? null
                        : (v) => setState(() => page = v),
                    labelType: NavigationRailLabelType.all,
                    destinations: const [
                      NavigationRailDestination(
                        icon: Icon(Icons.add_photo_alternate_outlined),
                        label: Text('Photos'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.router_outlined),
                        label: Text('Frame library'),
                      ),
                    ],
                  ),
                Expanded(
                  child: AbsorbPointer(absorbing: busy, child: content),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: page,
              onDestinationSelected: busy
                  ? null
                  : (v) => setState(() => page = v),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.add_photo_alternate_outlined),
                  label: 'Photos',
                ),
                NavigationDestination(
                  icon: Icon(Icons.router_outlined),
                  label: 'Frame library',
                ),
              ],
            ),
    );
  }
}
