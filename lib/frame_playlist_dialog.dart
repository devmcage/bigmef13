import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'frame_bridge.dart';

String frameFolderLabel(String folder) =>
    folder.isEmpty ? 'Uncategorized' : folder;
String framePhotoLabel(String path) => path.split('/').last;

class FramePlaylistDialog extends StatefulWidget {
  final FrameBridge bridge;
  final Map<String, dynamic> initial;
  final List<String> selected;
  final bool canSave;
  final Future<Uint8List> Function(String) thumbnail;
  const FramePlaylistDialog({
    super.key,
    required this.bridge,
    required this.initial,
    required this.selected,
    required this.canSave,
    required this.thumbnail,
  });

  @override
  State<FramePlaylistDialog> createState() => _FramePlaylistDialogState();
}

class _FramePlaylistDialogState extends State<FramePlaylistDialog> {
  static const periods = {
    30: 'Half hour',
    720: '12 hours',
    1440: '1 day',
    10080: '1 week',
    0: 'Custom',
  };
  late final paths = List<String>.from(widget.initial['paths'] as List);
  late final List<String> baseline;
  late final available = (widget.initial['files'] as List)
      .map((v) => Map<String, dynamic>.from(v as Map))
      .toList();
  late final minutes = TextEditingController(
    text: '${(widget.initial['config'] as Map)['interval'] ?? 60}',
  );
  late int period = periods.containsKey(int.tryParse(minutes.text))
      ? int.parse(minutes.text)
      : 0;
  late bool shuffle = (widget.initial['config'] as Map)['order'] == 'random';
  late bool playing = (widget.initial['config'] as Map)['sdcardMode'] == 1;
  bool saving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    baseline = List<String>.of(paths);
  }

  @override
  void dispose() {
    minutes.dispose();
    super.dispose();
  }

  bool get missing => paths.any((p) => !available.any((v) => v['path'] == p));

  void _reorder(int from, int to) => setState(() {
    paths.insert(to, paths.removeAt(from));
  });

  void _add(Iterable<String> additions) => setState(() {
    for (final path in additions) {
      if (!paths.contains(path) && available.any((v) => v['path'] == path)) {
        paths.add(path);
      }
    }
    error = null;
  });

  Future<void> _pick() async {
    final chosen = await showDialog<List<String>>(
      context: context,
      builder: (_) => _PlaylistPhotoPicker(
        files: available,
        folders: List<String>.from(widget.initial['folders'] as List),
        existing: paths.toSet(),
        thumbnail: widget.thumbnail,
      ),
    );
    if (chosen != null && mounted) _add(chosen);
  }

  Future<void> _save() async {
    final interval = int.tryParse(minutes.text);
    if (interval == null || interval < 1 || interval > 10080) {
      setState(() => error = 'Choose an interval of 1–10080 minutes.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final result = Map<String, dynamic>.from(
        await widget.bridge.call('save-playlist', {
          'paths': List.of(paths),
          'expectedPaths': baseline,
          'interval': interval,
          'shuffle': shuffle,
          'playing': playing,
          'confirm': true,
        }) as Map,
      );
      if (result['verified'] != true) {
        throw StateError(
          'The frame did not verify the saved playlist. Reopen it before retrying.',
        );
      }
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      if (mounted) {
        setState(() => error = '$e'.replaceFirst(RegExp(r'^Bad state: '), ''));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      title: const Text('Slideshow playlist'),
      content: SizedBox(
        width: 760,
        height: (MediaQuery.sizeOf(context).height * .65).clamp(280, 680),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${paths.length} photos · ${playing ? 'Slideshow will play' : 'Slideshow will stay paused'}',
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: saving ? null : _pick,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: const Text('Add photos'),
                  ),
                  if (widget.selected.any((p) => !paths.contains(p)))
                    TextButton(
                      onPressed: saving ? null : () => _add(widget.selected),
                      child: Text(
                        'Add gallery selection (${widget.selected.length})',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                shuffle
                    ? 'Shuffle is on. Saved order is used when shuffle is off.'
                    : 'Drag to reorder, or use a photo’s menu to move or remove it.',
                style: const TextStyle(fontSize: 12),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (missing)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Some photos are no longer available. Remove them before saving.',
                  ),
                ),
              if (saving) const LinearProgressIndicator(),
              const SizedBox(height: 8),
              SizedBox(
                height: (MediaQuery.sizeOf(context).height * .3).clamp(
                  150,
                  300,
                ),
                child: paths.isEmpty
                    ? const Center(
                        child: Text(
                          'Your playlist is empty. Add photos from the frame.',
                        ),
                      )
                    : ReorderableListView.builder(
                        buildDefaultDragHandles: false,
                        itemCount: paths.length,
                        onReorderItem: saving ? (_, _) {} : _reorder,
                        itemBuilder: (context, index) {
                          final path = paths[index];
                          final match = available
                              .where((v) => v['path'] == path)
                              .firstOrNull;
                          return ListTile(
                            key: ValueKey('$index:$path'),
                            contentPadding: EdgeInsets.zero,
                            leading: match == null
                                ? const Icon(Icons.broken_image_outlined)
                                : _PlaylistThumbnail(
                                    path: path,
                                    load: widget.thumbnail,
                                  ),
                            title: Text(
                              '${index + 1}. ${framePhotoLabel(path)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              match == null
                                  ? 'Not found on frame'
                                  : frameFolderLabel(match['folder'] as String),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!saving)
                                  ReorderableDragStartListener(
                                    index: index,
                                    child: const Padding(
                                      padding: EdgeInsets.all(8),
                                      child: Icon(Icons.drag_handle),
                                    ),
                                  ),
                                PopupMenuButton<String>(
                                  tooltip:
                                      'Playlist photo ${index + 1} actions',
                                  enabled: !saving,
                                  onSelected: (action) => setState(() {
                                    if (action == 'remove') {
                                      paths.removeAt(index);
                                    } else {
                                      final to =
                                          index + (action == 'up' ? -1 : 1);
                                      final p = paths.removeAt(index);
                                      paths.insert(to, p);
                                    }
                                  }),
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      value: 'up',
                                      enabled: index > 0,
                                      child: const Text('Move up'),
                                    ),
                                    PopupMenuItem(
                                      value: 'down',
                                      enabled: index < paths.length - 1,
                                      child: const Text('Move down'),
                                    ),
                                    const PopupMenuItem(
                                      value: 'remove',
                                      child: Text('Remove from playlist'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
              const Divider(),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 220,
                    child: DropdownButtonFormField<int>(
                      key: ValueKey(period),
                      initialValue: period,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Change photo every',
                      ),
                      items: periods.entries
                          .map(
                            (e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(e.value),
                            ),
                          )
                          .toList(),
                      onChanged: saving
                          ? null
                          : (v) => setState(() {
                              period = v!;
                              if (v != 0) minutes.text = '$v';
                            }),
                    ),
                  ),
                  if (period == 0)
                    SizedBox(
                      width: 150,
                      child: TextField(
                        controller: minutes,
                        enabled: !saving,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Minutes',
                          helperText: '1–10080',
                        ),
                      ),
                    ),
                  FilterChip(
                    label: const Text('Shuffle photos'),
                    selected: shuffle,
                    onSelected: saving
                        ? null
                        : (v) => setState(() => shuffle = v),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Play slideshow after saving'),
                value: playing,
                onChanged: saving ? null : (v) => setState(() => playing = v),
              ),
              if (!widget.canSave)
                const Text(
                  'Restart the local helper and refresh this page to enable saving.',
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving || paths.isEmpty || missing || !widget.canSave
              ? null
              : _save,
          child: Text(saving ? 'Saving…' : 'Save playlist'),
        ),
      ],
    ),
  );
}

class _PlaylistThumbnail extends StatelessWidget {
  final String path;
  final Future<Uint8List> Function(String) load;
  const _PlaylistThumbnail({required this.path, required this.load});
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 44,
    height: 44,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: FutureBuilder<Uint8List>(
        future: load(path),
        builder: (_, snapshot) => snapshot.hasData
            ? Image.memory(
                snapshot.data!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(Icons.image_outlined),
              )
            : const Icon(Icons.image_outlined),
      ),
    ),
  );
}

class _PlaylistPhotoPicker extends StatefulWidget {
  final List<Map<String, dynamic>> files;
  final List<String> folders;
  final Set<String> existing;
  final Future<Uint8List> Function(String) thumbnail;
  const _PlaylistPhotoPicker({
    required this.files,
    required this.folders,
    required this.existing,
    required this.thumbnail,
  });
  @override
  State<_PlaylistPhotoPicker> createState() => _PlaylistPhotoPickerState();
}

class _PlaylistPhotoPickerState extends State<_PlaylistPhotoPicker> {
  String folder = '*';
  final chosen = <String>{};
  @override
  Widget build(BuildContext context) {
    final files = widget.files
        .where((f) => folder == '*' || f['folder'] == folder)
        .toList();
    return AlertDialog(
      title: const Text('Add frame photos'),
      content: SizedBox(
        width: 640,
        height: (MediaQuery.sizeOf(context).height * .55).clamp(220, 560),
        child: Column(
          children: [
            DropdownButtonFormField<String>(
              initialValue: folder,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Folder'),
              items: [
                const DropdownMenuItem(value: '*', child: Text('All folders')),
                for (final f in widget.folders)
                  DropdownMenuItem(value: f, child: Text(frameFolderLabel(f))),
              ],
              onChanged: (v) => setState(() => folder = v!),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: files.isEmpty
                  ? const Center(child: Text('No photos in this folder.'))
                  : ListView.builder(
                      itemCount: files.length,
                      itemBuilder: (_, i) {
                        final f = files[i], path = f['path'] as String;
                        final exists = widget.existing.contains(path);
                        return CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          secondary: _PlaylistThumbnail(
                            path: path,
                            load: widget.thumbnail,
                          ),
                          title: Text(
                            framePhotoLabel(path),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            exists
                                ? 'Already in playlist'
                                : frameFolderLabel(f['folder'] as String),
                          ),
                          value: exists || chosen.contains(path),
                          onChanged: exists
                              ? null
                              : (v) => setState(() {
                                  if (v == true) {
                                    chosen.add(path);
                                  } else {
                                    chosen.remove(path);
                                  }
                                }),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: chosen.isEmpty
              ? null
              : () => Navigator.pop(context, chosen.toList()),
          child: Text(
            'Add ${chosen.length} ${chosen.length == 1 ? 'photo' : 'photos'}',
          ),
        ),
      ],
    );
  }
}
