import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;

import 'frame_bridge.dart';
import 'frame_playlist_dialog.dart';
import 'frame_folders_dialog.dart';
import 'image_editor.dart';
import 'library.dart';
import 'models.dart';
import 'processing.dart';
import 'render_async.dart';

class FramePage extends StatefulWidget {
  final Library library;
  final Photo? photo;
  final FrameBridge? bridge;
  final ImageRenderer? renderer;
  const FramePage({
    super.key,
    required this.library,
    this.photo,
    this.bridge,
    this.renderer,
  });
  @override
  State<FramePage> createState() => _FramePageState();
}

class _FramePageState extends State<FramePage> {
  static const intervalPeriods = <int, String>{
    30: 'Half hour',
    720: '12 hours',
    1440: '1 day',
    10080: '1 week',
    0: 'Custom',
  };
  late final FrameBridge bridge = widget.bridge ?? FrameBridge();
  final host = TextEditingController();
  final minutes = TextEditingController(text: '60');
  final search = TextEditingController();
  Map<String, dynamic>? device, config;
  List<String> files = [];
  final folders = <String, List<String>>{};
  final selected = <String>[];
  final images = <String, Future<_FrameImage>>{};
  List<Map<String, dynamic>> discovered = [];
  bool scanning = false;
  String folder = '',
      query = '',
      message = 'Checking the local frame connection…';
  String? listedFolder;
  int visibleCount = 24;
  int intervalPeriod = 0;
  String? failure;
  bool busy = false, shuffle = false, cipher = false, slideshow = false;
  int connectionGeneration = 0;

  @override
  void initState() {
    super.initState();
    _run(() async {
      final status = await bridge.status();
      device = status['device'] as Map<String, dynamic>?;
      cipher = status['cipherReady'] == true;
      if (device != null) {
        host.text = device!['host'] as String? ?? host.text;
        await _list();
        await _readMode();
      } else {
        message = 'Wake your F13, enter its Wi-Fi address and connect to browse its photos.';
      }
    });
  }

  @override
  void dispose() {
    if (widget.bridge == null) bridge.close();
    host.dispose();
    minutes.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      failure = null;
    });
    try {
      await work();
    } catch (e) {
      final detail = '$e'.replaceFirst(RegExp(r'^Bad state: '), '');
      failure =
          RegExp('ECONNREFUSED|ETIMEDOUT|EHOSTUNREACH|ENETUNREACH')
              .hasMatch(detail)
          ? 'Could not reach the frame at ${host.text}. Wake the frame and use Find my frame, or check its IP address.'
          : detail == 'Unknown frame operation.'
          ? 'Restart the local helper with Start-Bigme-Studio.bat to enable the latest frame controls.'
          : detail;
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> _list() async {
    final data =
        await bridge.call('list', {'dir': folder}) as Map<String, dynamic>;
    if (!mounted) return;
    final next = List<String>.from(data['files'] as List);
    if (listedFolder == folder) {
      selected.removeWhere(
        (path) => files.contains(path) && !next.contains(path),
      );
    }
    files = next;
    listedFolder = folder;
    folders[folder] = List<String>.from(data['dirs'] as List);
    message =
        '${files.length} photos in ${folder.isEmpty ? 'Uncategorized' : folder.split('/').last}. Originals stay on your frame.';
  }

  Future<void> _readMode() async {
    if (!cipher) return;
    try {
      final value = Map<String, dynamic>.from(
        await bridge.call('config') as Map,
      );
      if (mounted) _acceptConfig(value);
    } catch (_) {
      config = null;
      rethrow;
    }
  }

  void _acceptConfig(Map<String, dynamic> value) {
    config = value;
    if (value['interval'] is num) {
      final interval = (value['interval'] as num).toInt();
      minutes.text = '$interval';
      intervalPeriod = intervalPeriods.containsKey(interval) ? interval : 0;
    }
    if (value['order'] != null) shuffle = value['order'] == 'random';
    slideshow = value['sdcardMode'] == 1;
  }

  Future<void> _pause() => _run(() async {
    try {
      final result = await bridge.call('stop', {'confirm': true}) as Map;
      if (!mounted) return;
      _acceptConfig(Map<String, dynamic>.from(result['config'] as Map));
      message = 'Slideshow paused. The frame keeps its last image.';
    } catch (_) {
      // Do not keep displaying an old "On frame: slideshow" badge when a
      // write may have succeeded but its saved mode could not be verified.
      config = null;
      rethrow;
    }
  });

  Future<void> _openFolder(String path) => _run(() async {
    folder = path;
    query = '';
    visibleCount = 24;
    search.clear();
    await _list();
  });

  Future<void> _manageFolders() async {
    Map<String, dynamic>? inventory;
    await _run(() async {
      inventory = Map<String, dynamic>.from(
        await bridge.call('inventory') as Map,
      );
    });
    if (inventory == null || !mounted) return;
    final chosen = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => FrameFoldersDialog(bridge: bridge, initial: inventory!),
    );
    if (!mounted) return;
    await _run(() async {
      folders.clear();
      selected.clear();
      images.clear();
      listedFolder = null;
      folder = '';
      await _list();
      if (chosen != null && chosen.isNotEmpty) {
        folder = chosen;
        await _list();
      }
      await _readMode();
    });
  }

  void _select(String path, bool value) => setState(() {
    if (value) {
      if (!selected.contains(path)) selected.add(path);
    } else {
      selected.remove(path);
    }
  });

  Future<_FrameImage> _image(String path, {bool thumbnail = false}) {
    final key = '${thumbnail ? 'thumb' : 'full'}:$path';
    return images.putIfAbsent(key, () async {
      final generation = connectionGeneration;
      final result = await bridge.call('image', {
        'path': path,
        'thumbnail': thumbnail,
      }) as Map;
      if (generation != connectionGeneration) {
        throw StateError('Frame connection changed. Open this photo again.');
      }
      var bytes = base64Decode(result['bytes'] as String);
      final panel = result['format'] == 'f13';
      if (panel) {
        bytes = await renderAsync(
          RenderRequest(bytes, const RenderSettings(), decodePanel: true),
        );
      }
      if (thumbnail && bytes.length > 512000) {
        final info = img.findDecoderForData(bytes)?.startDecode(bytes);
        final landscape = (info?.width ?? 4) >= (info?.height ?? 3);
        bytes = await renderAsync(
          RenderRequest(
            bytes,
            RenderSettings(
              width: landscape ? 320 : 240,
              height: landscape ? 240 : 320,
              quantize: false,
            ),
          ),
        );
      }
      return _FrameImage(bytes, result['source'] as String, panel);
    });
  }

  Future<void> _openPhoto(String path) async {
    _FrameImage? image;
    await _run(() async {
      image = await _image(path);
    });
    if (image == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<FrameTransferResult>(
        builder: (_) => ImageEditor(
          library: widget.library,
          bytes: image!.bytes,
          name: path.split('/').last,
          sourceNote: image!.panel
              ? 'Reconstructed from the frame’s six-ink panel data. Original colors cannot be recovered; source file is kept.'
              : 'Full image read from your frame. Edits are saved as a new copy.',
          frameBridge: bridge,
          renderer: widget.renderer,
        ),
      ),
    );
    if (mounted) {
      await _run(() async {
        folder = '';
        images.clear();
        await _list();
        await _readMode();
      });
    }
  }

  Future<void> _applyMode() => _run(() async {
    if (slideshow) {
      final interval = int.tryParse(minutes.text);
      if (interval == null || interval < 1 || interval > 10080) {
        throw ArgumentError(
          'Choose an interval of 1-10080 minutes (up to 1 week).',
        );
      }
      await bridge.call('start', {
        'paths': List.of(selected),
        'interval': interval,
        'shuffle': shuffle,
        'confirm': true,
      });
      message = 'Slideshow settings saved and read back. Check the frame for the next screen refresh.';
    } else {
      await bridge.call('static', {'path': selected.single, 'confirm': true});
      message = 'Static mode saved. Selected image refresh requested; check the frame display.';
    }
    await _readMode();
  });

  Future<void> _delete() async {
    final paths = List<String>.of(selected);
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${paths.length} photos from the frame?'),
        content: SingleChildScrollView(
          child: Text(
            '${paths.join('\n')}\n\nThese files will be permanently removed from the SD card. This cannot be undone.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete permanently'),
          ),
        ],
      ),
    );
    if (answer != true) return;
    await _run(() async {
      try {
        await bridge.call('delete', {'paths': paths, 'confirm': true});
      } catch (_) {
        // A batch can stop after removing only some photos. Refresh the
        // selection, while retaining the original failure for the user.
        images.clear();
        try {
          await _list();
        } catch (_) {}
        rethrow;
      }
      selected.removeWhere(paths.contains);
      images.clear();
      await _list();
      message = 'Deletion verified on the frame.';
    });
  }

  Future<void> _editPlaylist() async {
    Map<String, dynamic>? initial;
    await _run(() async {
      initial = Map<String, dynamic>.from(await bridge.call('playlist') as Map);
    });
    if (initial == null || !mounted) return;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => FramePlaylistDialog(
        bridge: bridge,
        initial: initial!,
        selected: List.of(selected),
        canSave: cipher,
        thumbnail: (path) async => (await _image(path, thumbnail: true)).bytes,
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _acceptConfig(Map<String, dynamic>.from(result['config'] as Map));
        message =
            'Playlist saved and verified on the frame. ${slideshow ? 'Slideshow is playing.' : 'Slideshow stays paused.'}';
        failure = null;
      });
    }
  }

  Future<void> _move() async {
    final paths = List<String>.of(selected);
    Map<String, dynamic>? inventory;
    await _run(() async {
      inventory = Map<String, dynamic>.from(
        await bridge.call('inventory') as Map,
      );
    });
    if (inventory == null || !mounted) return;
    final photos = (inventory!['files'] as List)
        .map((v) => Map<String, dynamic>.from(v as Map))
        .toList();
    final options = List<String>.from(inventory!['folders'] as List)
        .where(
          (dir) => !paths.every(
            (p) => photos.any((v) => v['path'] == p && v['folder'] == dir),
          ),
        )
        .toList();
    if (options.isEmpty) {
      setState(() => message = 'No other frame folders are available.');
      return;
    }
    var destination = options.first;
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Move ${paths.length} ${paths.length == 1 ? 'photo' : 'photos'}',
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'The photos, originals and thumbnails move together. Slideshow references are updated to the new folder.',
              ),
              const SizedBox(height: 20),
              DropdownButtonFormField<String>(
                initialValue: destination,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Destination folder',
                ),
                items: options
                    .map(
                      (dir) => DropdownMenuItem(
                        value: dir,
                        child: Text(frameFolderLabel(dir)),
                      ),
                    )
                    .toList(),
                onChanged: (v) => destination = v!,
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
            onPressed: () => Navigator.pop(context, destination),
            child: const Text('Move photos'),
          ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    await _run(() async {
      final result = Map<String, dynamic>.from(
        await bridge.call('move', {
          'paths': paths,
          'destination': chosen,
          'confirm': true,
        }) as Map,
      );
      final moved = (result['moved'] as List)
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList();
      for (var i = 0; i < selected.length; i++) {
        final change = moved.where((v) => v['from'] == selected[i]).firstOrNull;
        if (change != null) selected[i] = change['to'] as String;
      }
      images.clear();
      if (result['verified'] == true) {
        folder = chosen;
        query = '';
        search.clear();
        visibleCount = 24;
      }
      await _list();
      await _readMode();
      if (result['verified'] != true) {
        throw StateError(
          result['error'] as String? ?? 'The move could not be verified. Refresh both folders before retrying.',
        );
      }
      message =
          '${moved.length} ${moved.length == 1 ? 'photo moved' : 'photos moved'} to ${frameFolderLabel(chosen)} and verified.${result['playlistUpdated'] == true ? ' Slideshow playlist updated.' : ''}';
    });
  }

  Widget _connection({bool horizontal = false}) => Card(
    key: const ValueKey('frame-connection'),
    margin: EdgeInsets.zero,
    elevation: 0,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                device == null ? Icons.wifi_off : Icons.check_circle_outline,
                color: device == null
                    ? Colors.grey
                    : Theme.of(context).colorScheme.primary,
              ),
              Text(
                device == null ? 'Connect your F13' : 'Bigme F13 connected',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 18,
                ),
              ),
              if (device != null)
                Text(
                  'Firmware ${device!['firmware']}${device!['battery'] == null ? '' : ' · ${device!['battery']}% battery'}',
                ),
            ],
          ),
          const SizedBox(height: 16),
          Flex(
            direction: horizontal ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: horizontal
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.stretch,
            children: [
              if (horizontal)
                Expanded(
                  child: TextField(
                    controller: host,
                    enabled: !busy,
                    onSubmitted: (_) => _connect(),
                    decoration: const InputDecoration(
                      labelText: 'Frame IP address',
                      prefixIcon: Icon(Icons.router_outlined),
                    ),
                  ),
                )
              else
                TextField(
                  controller: host,
                  enabled: !busy,
                  onSubmitted: (_) => _connect(),
                  decoration: const InputDecoration(
                    labelText: 'Frame IP address',
                    prefixIcon: Icon(Icons.router_outlined),
                  ),
                ),
              SizedBox(width: horizontal ? 16 : 0, height: horizontal ? 0 : 16),
              SizedBox(
                width: horizontal ? 160 : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('frame-reconnect'),
                      onPressed: busy ? null : _connect,
                      icon: const Icon(Icons.wifi),
                      label: Text(
                        device == null ? 'Connect frame' : 'Reconnect',
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('frame-discover'),
                      onPressed: busy ? null : _discover,
                      icon: const Icon(Icons.search),
                      label: Text(scanning ? 'Searching...' : 'Find my frame'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('frame-refresh'),
                      onPressed: device == null || busy
                          ? null
                          : () => _run(() async {
                              images.clear();
                              await _list();
                              await _readMode();
                            }),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (device == null)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'Wake your frame and use the same Wi-Fi. Find my frame searches your local network and direct-transfer address.',
                style: TextStyle(fontSize: 12),
              ),
            ),
        ],
      ),
    ),
  );

  Future<void> _discover() => _run(() async {
    setState(() {
      scanning = true;
      discovered = [];
      message = 'Searching your local network for an awake F13. This can take up to 45 seconds...';
    });
    try {
      final result =
          await bridge.call('discover', {'hint': host.text.trim()}) as Map;
      if (!mounted) return;
      discovered = (result['devices'] as List)
          .map((value) => Map<String, dynamic>.from(value as Map))
          .toList();
      if (discovered.length == 1) {
        final address = discovered.single['host'] as String;
        await _connectHost(address);
        message = 'Found your F13 at $address. $message';
      } else if (discovered.isEmpty) {
        message =
            'No awake F13 found after checking ${result['checked']} addresses. Wake the frame, check that it is on the same Wi-Fi, then try again.'
            '${result['limited'] == true ? ' This is a large network; the scan covered nearby /24 subnets. You can still enter an IP manually.' : ''}';
      } else {
        message =
            '${discovered.length} F13 frames found. Choose one above to connect.';
      }
    } finally {
      scanning = false;
    }
  });

  Future<void> _connect() => _run(() => _connectHost(host.text.trim()));

  Future<void> _connectHost(String address) async {
    if (!mounted) return;
    host.text = address;
    connectionGeneration++;
    device = null;
    config = null;
    images.clear();
    files = [];
    folders.clear();
    selected.clear();
    discovered = [];
    folder = '';
    device = Map<String, dynamic>.from(
      await bridge.call('connect', {'host': address}) as Map,
    );
    await _list();
    await _readMode();
  }

  Widget _mode() => Card(
    key: const ValueKey('frame-mode'),
    margin: EdgeInsets.zero,
    elevation: 0,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Frame mode',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              Text(
                config == null
                    ? 'Current mode unknown'
                    : config!['sdcardMode'] == 1
                    ? 'On frame: slideshow'
                    : 'On frame: static image',
                style: const TextStyle(fontSize: 13, color: Color(0xff526860)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                avatar: const Icon(Icons.image_outlined, size: 18),
                label: const Text('Single static image'),
                selected: !slideshow,
                onSelected: busy
                    ? null
                    : (_) => setState(() {
                        slideshow = false;
                      }),
              ),
              ChoiceChip(
                avatar: const Icon(Icons.slideshow_outlined, size: 18),
                label: const Text('Slideshow'),
                selected: slideshow,
                onSelected: busy
                    ? null
                    : (_) => setState(() {
                        slideshow = true;
                      }),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            slideshow
                ? 'Select photos below in playback order, then apply. You can select across folders.'
                : 'Select one photo below, then apply to keep it on the display.',
          ),
          if (config != null &&
              (config!['interval'] == null || config!['order'] == null))
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'The frame reports a paused mode without interval/order settings. Choose the interval and order before starting a new slideshow.',
              ),
            ),
          if (slideshow) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 16,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 240,
                  child: DropdownButtonFormField<int>(
                    key: ValueKey(intervalPeriod),
                    initialValue: intervalPeriod,
                    decoration: const InputDecoration(
                      labelText: 'Change photo every',
                    ),
                    items: [
                      for (final period in intervalPeriods.entries)
                        DropdownMenuItem(
                          value: period.key,
                          child: Text(period.value),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) {
                            if (value == null) return;
                            setState(() {
                              intervalPeriod = value;
                              if (value != 0) minutes.text = '$value';
                            });
                          },
                  ),
                ),
                if (intervalPeriod == 0)
                  SizedBox(
                    width: 210,
                    child: TextField(
                      controller: minutes,
                      enabled: !busy,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Interval (minutes)',
                        helperText: '1-10080 minutes · up to 1 week',
                      ),
                    ),
                  ),
                FilterChip(
                  label: const Text('Shuffle photos'),
                  selected: shuffle,
                  onSelected: busy
                      ? null
                      : (v) => setState(() {
                          shuffle = v;
                        }),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed:
                    device == null ||
                        busy ||
                        !cipher ||
                        (slideshow ? selected.isEmpty : selected.length != 1)
                    ? null
                    : _applyMode,
                icon: const Icon(Icons.check),
                label: const Text('Apply frame mode'),
              ),
              OutlinedButton(
                onPressed: device == null || busy || !cipher ? null : _pause,
                child: const Text('Pause slideshow'),
              ),
              OutlinedButton.icon(
                onPressed: device == null || busy ? null : _editPlaylist,
                icon: const Icon(Icons.playlist_play),
                label: const Text('Slideshow playlist'),
              ),
            ],
          ),
          if (!cipher)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'Frame controls are unavailable. Restart the local helper and refresh this page.',
              ),
            ),
        ],
      ),
    ),
  );

  Widget _controls() => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < 900) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _connection(horizontal: box.maxWidth >= 460),
            const SizedBox(height: 20),
            _mode(),
          ],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 440, child: _connection(horizontal: true)),
            const SizedBox(width: 20),
            Expanded(child: _mode()),
          ],
        ),
      );
    },
  );

  Widget _status() {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: SizedBox(
        width: double.infinity,
        child: Card(
          key: const ValueKey('frame-status'),
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 16,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      failure != null
                          ? Icons.error_outline
                          : busy
                          ? Icons.sync
                          : Icons.info_outline,
                      color: failure != null ? colors.error : colors.primary,
                      size: 22,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            failure != null
                                ? 'Needs attention'
                                : busy
                                ? 'Working'
                                : 'Frame status',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          SelectableText(
                            failure ?? message,
                            style: TextStyle(
                              color: failure != null
                                  ? colors.error
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (discovered.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 16),
                      const Text('More than one F13 found. Choose your frame:'),
                      for (final match in discovered)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.photo_size_select_actual_outlined,
                          ),
                          title: Text('${match['host']}'),
                          subtitle: Text(
                            'Firmware ${match['firmware']} · Serial ${match['serial']}',
                          ),
                          trailing: OutlinedButton(
                            onPressed: busy
                                ? null
                                : () => _run(
                                    () => _connectHost(match['host'] as String),
                                  ),
                            child: const Text('Connect'),
                          ),
                        ),
                    ],
                  ),
                ),
              if (busy) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _folderNode(String path, String name, int depth) => Column(
    children: [
      ListTile(
        dense: true,
        selected: folder == path,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding: EdgeInsets.only(left: 12.0 + depth * 16, right: 12),
        leading: Icon(
          folder == path ? Icons.folder_open : Icons.folder_outlined,
        ),
        title: Text(name, overflow: TextOverflow.ellipsis),
        onTap: busy ? null : () => _openFolder(path),
      ),
      if (path.isNotEmpty && depth < 8)
        for (final name in folders[path] ?? <String>[])
          _folderNode('$path/$name', name, depth + 1),
    ],
  );

  Widget _folderTree() => Card(
    margin: EdgeInsets.zero,
    elevation: 0,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'FRAME STORAGE',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ListTile(
            key: const ValueKey('frame-photos-root'),
            dense: true,
            leading: const Icon(Icons.sd_storage_outlined),
            title: const Text('SD card / Photos'),
            selected: folder.isEmpty,
            onTap: busy || device == null ? null : () => _openFolder(''),
          ),
          TextButton.icon(
            onPressed: busy || device == null ? null : _manageFolders,
            icon: const Icon(Icons.folder_copy_outlined, size: 18),
            label: const Text('Manage folders'),
          ),
          _folderNode('', 'Uncategorized', 1),
          for (final dir in folders[''] ?? <String>[]) _folderNode(dir, dir, 1),
        ],
      ),
    ),
  );

  Widget _tile(String path) => Card(
    clipBehavior: Clip.antiAlias,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(
        color: selected.contains(path)
            ? Theme.of(context).colorScheme.primary
            : const Color(0xffe1e6e2),
        width: selected.contains(path) ? 2 : 1,
      ),
    ),
    child: Column(
      children: [
        Expanded(
          child: InkWell(
            onTap: busy ? null : () => _openPhoto(path),
            child: SizedBox(
              width: double.infinity,
              child: FutureBuilder<_FrameImage>(
                future: _image(path, thumbnail: true),
                builder: (context, snap) {
                  if (snap.hasData) {
                    return Image.memory(
                      snap.data!.bytes,
                      fit: BoxFit.cover,
                      cacheWidth: 400,
                      errorBuilder: (_, _, _) =>
                          const Center(child: Text('Preview unavailable')),
                    );
                  }
                  if (snap.hasError) {
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.image_not_supported_outlined,
                          size: 32,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Preview unavailable',
                          style: TextStyle(fontSize: 12),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            images.remove('thumb:$path');
                            images.remove('full:$path');
                          }),
                          child: const Text('Retry'),
                        ),
                      ],
                    );
                  }
                  return const Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        CheckboxListTile(
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          value: selected.contains(path),
          onChanged: busy ? null : (v) => _select(path, v ?? false),
          title: Text(
            path.split('/').last,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: const TextStyle(fontSize: 12),
          ),
          subtitle: Text(
            selected.contains(path)
                ? 'Selected · ${selected.indexOf(path) + 1}'
                : path.contains('_postprocessed')
                ? 'F13 preprocessed copy'
                : 'Tap image to view & edit',
            style: const TextStyle(fontSize: 11),
          ),
        ),
      ],
    ),
  );

  Widget _gallery() {
    final visible = files
        .where((p) => p.toLowerCase().contains(query.toLowerCase()))
        .toList();
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xffd7dfd9)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x080f3026),
            blurRadius: 18,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colors.primary.withAlpha(20),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.photo_library_outlined,
                  color: colors.primary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Folder photos',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${visible.length} ${visible.length == 1 ? 'photo' : 'photos'}',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: busy ? null : () => _openFolder(''),
                icon: const Icon(Icons.home_outlined, size: 18),
                label: const Text('Photos'),
              ),
              if (folder.isNotEmpty)
                for (var i = 0; i < folder.split('/').length; i++) ...[
                  const Icon(Icons.chevron_right, size: 18),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => _openFolder(
                            folder.split('/').take(i + 1).join('/'),
                          ),
                    child: Text(folder.split('/')[i]),
                  ),
                ]
              else
                const Text('/ Uncategorized'),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: search,
            decoration: const InputDecoration(
              hintText: 'Search this folder',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() {
              query = v;
              visibleCount = 24;
            }),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                onPressed: busy || visible.isEmpty
                    ? null
                    : () => setState(() {
                        for (final p in visible) {
                          if (!selected.contains(p)) selected.add(p);
                        }
                      }),
                child: const Text('Select folder photos'),
              ),
              if (selected.isNotEmpty)
                TextButton(
                  onPressed: busy ? null : () => setState(selected.clear),
                  child: Text('Clear ${selected.length} selected'),
                ),
              if (selected.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: busy ? null : _move,
                  icon: const Icon(Icons.drive_file_move_outlined, size: 18),
                  label: const Text('Move to folder'),
                ),
              if (selected.isNotEmpty)
                TextButton.icon(
                  onPressed: busy ? null : _delete,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Delete selected'),
                ),
            ],
          ),
          if (selected.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Selected photos · ${selected.length} photos',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  SizedBox(
                    height: 48,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (var i = 0; i < selected.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: InputChip(
                              label: Text(
                                '${i + 1}. ${selected[i].split('/').last}',
                                overflow: TextOverflow.ellipsis,
                              ),
                              onDeleted: busy
                                  ? null
                                  : () => _select(selected[i], false),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (visible.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  const Icon(
                    Icons.photo_library_outlined,
                    size: 42,
                    color: Colors.grey,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    query.isNotEmpty
                        ? 'No matching photos'
                        : device == null
                        ? 'Your frame photos will appear here'
                        : 'No photos in this folder',
                    style: const TextStyle(fontSize: 20),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    device == null
                        ? 'Connect your frame above to browse its SD card.'
                        : 'Choose a folder, or import a photo in Photos and send it here.',
                  ),
                ],
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 245,
                mainAxisExtent: 235,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
              ),
              itemCount: visible.take(visibleCount).length,
              itemBuilder: (_, i) => _tile(visible[i]),
            ),
          if (visible.length > visibleCount)
            Padding(
              padding: const EdgeInsets.all(16),
              child: OutlinedButton(
                onPressed: () => setState(() {
                  visibleCount += 24;
                }),
                child: Text(
                  'Load more photos (${visible.length - visibleCount} remaining)',
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Frame library',
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        const Text(
          'Photos stored on your F13. Choose what appears on its display.',
        ),
        const SizedBox(height: 20),
        _controls(),
        const SizedBox(height: 20),
        _status(),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, box) => box.maxWidth >= 900
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 230, child: _folderTree()),
                    const SizedBox(width: 20),
                    Expanded(child: _gallery()),
                  ],
                )
              : Column(
                  children: [
                    ExpansionTile(
                      title: const Text('Folders on frame'),
                      leading: const Icon(Icons.folder_outlined),
                      children: [_folderTree()],
                    ),
                    const SizedBox(height: 16),
                    _gallery(),
                  ],
                ),
        ),
        const SizedBox(height: 24),
        const Text(
          'Saved settings are checked with the frame. Its display can take a moment to refresh.',
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
      ],
    ),
  );
}

class _FrameImage {
  final Uint8List bytes;
  final String source;
  final bool panel;
  _FrameImage(this.bytes, this.source, this.panel);
}
