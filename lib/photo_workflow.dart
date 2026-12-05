import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'crop_dialog.dart';
import 'dither_options.dart';
import 'color_preset_dialog.dart';
import 'frame_bridge.dart';
import 'library.dart';
import 'models.dart';
import 'processing.dart';
import 'render_async.dart';

typedef ImageRenderer = Future<Uint8List> Function(RenderRequest request);

class FrameTransferResult {
  final String path;
  FrameTransferResult(this.path);
}

/// One session, one immutable source, one direct route to the frame.
class ImageEditor extends StatefulWidget {
  final Library library;
  final Uint8List bytes;
  final String name;
  final String? sourceNote;
  final Photo? sourcePhoto;
  final RenderSettings? initialSettings;
  final FrameBridge? frameBridge;
  final ImageRenderer? renderer;
  const ImageEditor({
    super.key,
    required this.library,
    required this.bytes,
    required this.name,
    this.sourceNote,
    this.sourcePhoto,
    this.initialSettings,
    this.frameBridge,
    this.renderer,
  });
  @override
  State<ImageEditor> createState() => _ImageEditorState();
}

class _ImageEditorState extends State<ImageEditor> {
  late final FrameBridge bridge = widget.frameBridge ?? FrameBridge();
  late RenderSettings settings;
  final host = TextEditingController();
  Map<String, dynamic>? device;
  List<Map<String, dynamic>> matches = [];
  int section = 3, revision = 0, previewRevision = 0;
  int presetRevision = 0;
  String? presetStatus;
  bool busy = false,
      rendering = false,
      updating = false,
      original = false,
      panelPreview = true,
      showNow = true,
      complete = false,
      cipherReady = false;
  String? error, connectionError, notice, uploadedPath;
  String activity = '';
  Uint8List? preview, previousPreview;
  Timer? debounce;
  ImageRenderer get render => widget.renderer ?? renderAsync;

  @override
  void initState() {
    super.initState();
    final info = img
        .findDecoderForData(widget.bytes)
        ?.startDecode(widget.bytes);
    final portrait = (info?.height ?? 1200) > (info?.width ?? 1600);
    settings =
        widget.initialSettings ??
        RenderSettings(
          width: portrait ? 1200 : 1600,
          height: portrait ? 1600 : 1200,
        );
    _loadConnection();
    _schedule();
  }

  @override
  void dispose() {
    debounce?.cancel();
    revision++;
    host.dispose();
    if (widget.frameBridge == null) bridge.close();
    super.dispose();
  }

  Future<void> _loadConnection() async {
    try {
      final status = await bridge.status();
      if (!mounted) return;
      setState(() {
        device = status['device'] as Map<String, dynamic>?;
        cipherReady = status['cipherReady'] == true;
        host.text = device?['host'] as String? ?? '';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          connectionError = _message(e);
        });
      }
    }
  }

  String _message(Object e) => '$e'.replaceFirst(RegExp(r'^Bad state: '), '');

  void _change(RenderSettings value) {
    setState(() {
      settings = value;
      presetStatus = null;
      error = null;
      notice = null;
    });
    _schedule();
  }

  void _go(int value) {
    setState(() {
      section = value;
      original = false;
      error = null;
    });
  }

  void _schedule() {
    revision++;
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 300), _preview);
  }

  Future<void> _preview() async {
    if (!mounted || rendering || complete) return;
    rendering = true;
    final version = revision;
    setState(() {
      updating = true;
    });
    try {
      final result = await render(
        RenderRequest(widget.bytes, settings.copyWith(quantize: panelPreview)),
      );
      if (mounted && version == revision) {
        setState(() {
          previousPreview = preview;
          preview = result;
          previewRevision = version;
        });
      }
    } catch (e) {
      if (mounted && version == revision) {
        setState(() {
          error = _message(e);
        });
      }
    } finally {
      rendering = false;
      if (mounted) {
        setState(() {
          updating = false;
        });
        if (version != revision) _preview();
      }
    }
  }

  Future<void> _work(String label, Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      activity = label;
      error = null;
      connectionError = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) {
        setState(() {
          error = _message(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          activity = '';
        });
      }
    }
  }

  Future<void> _connect(String address) async {
    final found = Map<String, dynamic>.from(
      await bridge.call('connect', {'host': address}) as Map,
    );
    if (mounted) {
      setState(() {
        device = found;
        host.text = address;
        matches = [];
      });
    }
  }

  Future<void> _find() => _work('Finding your frame...', () async {
    final result =
        await bridge.call('discover', {'hint': host.text.trim()}) as Map;
    if (!mounted) return;
    matches = (result['devices'] as List)
        .map((v) => Map<String, dynamic>.from(v as Map))
        .toList();
    if (matches.length == 1) {
      await _connect(matches.single['host'] as String);
    } else if (matches.isEmpty) {
      throw StateError(
        'No F13 responded. Wake the frame, check that it is on the same Wi-Fi, then try again.',
      );
    }
  });

  Future<Photo> _backup(Uint8List png, {bool panel = true}) async {
    final stem = p.basenameWithoutExtension(widget.name);
    final photo = await widget.library.importBytes(
      png,
      '${stem}_${panel ? 'postprocessed' : 'edited'}_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    photo.sourceId = widget.sourcePhoto?.id;
    photo.recipe = settings.copyWith(quantize: panel);
    await widget.library.save();
    return photo;
  }

  Future<void> _saveLocal() => _work('Saving an edited copy...', () async {
    await _backup(
      await render(
        RenderRequest(widget.bytes, settings.copyWith(quantize: false)),
      ),
      panel: false,
    );
    if (mounted) {
      notice = 'Edited copy saved in Photos. Your original is kept.';
    }
  });

  Future<void>
  _send() => _work(uploadedPath == null ? 'Preparing your photo...' : 'Requesting display refresh...', () async {
    // Recheck the currently selected helper connection before any upload.
    final status = await bridge.status();
    final current = status['device'] as Map<String, dynamic>?;
    if (current == null ||
        current['serial'] != device?['serial'] ||
        current['host'] != device?['host']) {
      throw StateError(
        'The frame connection changed. Reconnect above before sending.',
      );
    }
    if (showNow && status['cipherReady'] != true) {
      throw StateError(
        'Frame controls are unavailable. Restart the local helper and refresh this page, or switch off Show on frame now to save it to the frame library.',
      );
    }
    if (uploadedPath == null) {
      final s = settings.copyWith(quantize: true);
      final png = await render(RenderRequest(widget.bytes, s));
      await _backup(png);
      final packed = await render(
        RenderRequest(png, s, packedF13: true, packOnly: true),
      );
      // The gallery companion stays continuous-tone, as in the official app.
      // Do not resize a six-ink dither into a second, grainy JPEG preview.
      final photo = await render(
        RenderRequest(widget.bytes, s.copyWith(quantize: false)),
      );
      final jpeg = await render(RenderRequest(photo, s, jpeg: true));
      final thumbnail = await render(
        RenderRequest(
          photo,
          s.copyWith(
            width: s.width < s.height ? 240 : 320,
            height: s.width < s.height ? 320 : 240,
          ),
          jpeg: true,
        ),
      );
      if (mounted) {
        setState(() {
          activity = 'Sending photo to ${device!['host']}...';
        });
      }
      final result = await bridge.call('upload', {
        'bytes': base64Encode(packed),
        'original': base64Encode(jpeg),
        'thumbnail': base64Encode(thumbnail),
        'copy': true,
        'processed': true,
        'confirm': true,
      }) as Map;
      if (result['verified'] != true) {
        throw StateError(
          'The frame did not verify the saved photo. Check its library before retrying.',
        );
      }
      uploadedPath = result['path'] as String;
    }
    if (showNow) {
      try {
        if (mounted) {
          setState(() {
            activity = 'Switching to this image...';
          });
        }
        await bridge.call('static', {'path': uploadedPath, 'confirm': true});
      } catch (e) {
        throw StateError(
          'Your photo is saved on the frame, but its display refresh was not verified. ${_message(e)} You can retry the display without uploading again.',
        );
      }
    }
    if (mounted) {
      setState(() {
        complete = true;
      });
    }
  });

  Future<void> _crop() async {
    final rect = await showDialog<Rect>(
      context: context,
      builder: (_) => CropDialog(
        bytes: widget.bytes,
        turns: settings.rotation,
        initial: Rect.fromLTRB(
          settings.cropLeft,
          settings.cropTop,
          settings.cropRight,
          settings.cropBottom,
        ),
      ),
    );
    if (rect != null) {
      _change(
        settings.copyWith(
          cropLeft: rect.left,
          cropTop: rect.top,
          cropRight: rect.right,
          cropBottom: rect.bottom,
        ),
      );
    }
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    void Function(double) change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(label), Text(value.toStringAsFixed(2))],
      ),
      Slider(
        value: value,
        min: min,
        max: max,
        onChanged: busy ? null : change,
        semanticFormatterCallback: (v) => '$label ${v.toStringAsFixed(2)}',
      ),
    ],
  );

  Widget _adjust() {
    final s = settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Adjust your photo',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        const Text(
          'Optional. Crop, rotate or change the fit. Your original stays unchanged.',
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => _change(
                s.copyWith(
                  rotation: (s.rotation + 3) % 4,
                  width: s.height,
                  height: s.width,
                  cropLeft: 0,
                  cropTop: 0,
                  cropRight: 1,
                  cropBottom: 1,
                ),
              ),
              icon: const Icon(Icons.rotate_left),
              label: const Text('Rotate left'),
            ),
            OutlinedButton.icon(
              onPressed: () => _change(
                s.copyWith(
                  rotation: (s.rotation + 1) % 4,
                  width: s.height,
                  height: s.width,
                  cropLeft: 0,
                  cropTop: 0,
                  cropRight: 1,
                  cropBottom: 1,
                ),
              ),
              icon: const Icon(Icons.rotate_right),
              label: const Text('Rotate right'),
            ),
            OutlinedButton.icon(
              onPressed: _crop,
              icon: const Icon(Icons.crop),
              label: const Text('Crop photo'),
            ),
          ],
        ),
        const SizedBox(height: 20),
        DropdownButtonFormField<String>(
          key: ValueKey('${s.width}x${s.height}'),
          initialValue: s.width < s.height ? 'portrait' : 'landscape',
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Frame orientation & output size',
          ),
          items: const [
            DropdownMenuItem(
              value: 'landscape',
              child: Text('Landscape · 1600 × 1200'),
            ),
            DropdownMenuItem(
              value: 'portrait',
              child: Text('Portrait · 1200 × 1600'),
            ),
          ],
          onChanged: (v) => _change(
            s.copyWith(
              width: v == 'portrait' ? 1200 : 1600,
              height: v == 'portrait' ? 1600 : 1200,
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Photos are resized to the F13’s screen resolution automatically.',
          style: TextStyle(fontSize: 12),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Fill the frame'),
          subtitle: Text(
            s.crop
                ? 'Trim edges to fill the screen'
                : 'Keep the whole photo, with margins if needed',
          ),
          value: s.crop,
          onChanged: (v) => _change(s.copyWith(crop: v)),
        ),
        TextButton(
          onPressed: () => _change(
            s.copyWith(
              rotation: 0,
              crop: false,
              cropLeft: 0,
              cropTop: 0,
              cropRight: 1,
              cropBottom: 1,
            ),
          ),
          child: const Text('Reset adjustments'),
        ),
      ],
    );
  }

  Future<void> _savePreset() async {
    final name = await showColorPresetDialog(
      context,
      existingNames: [
        'Natural / portraits',
        'Artwork / text',
        'Lift shadows',
        ...widget.library.colorPresets.map((preset) => preset.name),
      ],
    );
    if (name == null || !mounted) return;
    final preset = ColorPreset(id: newId(), name: name, settings: settings);
    await _work('Saving preset...', () async {
      widget.library.colorPresets.add(preset);
      try {
        await widget.library.save();
      } catch (_) {
        widget.library.colorPresets.remove(preset);
        rethrow;
      }
      if (mounted) {
        setState(() => presetStatus = 'Saved: ${preset.name}');
      }
    });
  }

  void _applyPreset(ColorPreset preset) {
    _change(preset.applyTo(settings));
    setState(() {
      presetRevision++;
      presetStatus = 'Applied: ${preset.name}';
    });
  }

  Future<void> _removePreset(ColorPreset preset) =>
      _work('Removing preset...', () async {
        final index = widget.library.colorPresets.indexOf(preset);
        if (index < 0) return;
        widget.library.colorPresets.removeAt(index);
        try {
          await widget.library.save();
        } catch (_) {
          widget.library.colorPresets.insert(index, preset);
          rethrow;
        }
      });

  Widget _builtInPresets() {
    final s = settings;
    final presets = <Widget>[
      ActionChip(
        label: const Text(
          'Natural / portraits',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onPressed: () => _change(
          s.copyWith(
            colorProfile: 'balanced',
            palette: RenderSettings.referencePalette,
            exposure: 0,
            contrast: 1,
            saturation: 1,
            gamma: 1,
            warmth: 0,
            sharpness: .2,
            dither: true,
            ditherMethod: 'floydSteinberg',
          ),
        ),
      ),
      ActionChip(
        label: const Text(
          'Artwork / text',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onPressed: () => _change(
          s.copyWith(
            colorProfile: 'balanced',
            palette: RenderSettings.referencePalette,
            exposure: 0,
            contrast: 1,
            saturation: 1,
            gamma: 1,
            warmth: 0,
            sharpness: .15,
            dither: true,
            ditherMethod: 'ordered',
          ),
        ),
      ),
      ActionChip(
        label: const Text(
          'Lift shadows',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onPressed: () => _change(
          s.copyWith(
            colorProfile: 'balanced',
            palette: RenderSettings.referencePalette,
            exposure: 0,
            contrast: .98,
            gamma: 1.08,
            warmth: 0,
          ),
        ),
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 430
          ? Row(
              children: [
                for (var i = 0; i < presets.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: presets[i]),
                ],
              ],
            )
          : Wrap(spacing: 8, runSpacing: 8, children: presets),
    );
  }

  Widget _presets() => Card(
    key: const ValueKey('color-presets-card'),
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Presets',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('save-color-preset'),
                onPressed: busy ? null : _savePreset,
                icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                label: const Text('Save preset'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _builtInPresets(),
          if (widget.library.colorPresets.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text(
              'Your presets',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in widget.library.colorPresets)
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: ValueKey('color-preset-${preset.id}'),
                          label: Text(
                            preset.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                          icon: const Icon(Icons.tune, size: 18),
                          onPressed: busy ? null : () => _applyPreset(preset),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Delete ${preset.name}',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: busy ? null : () => _removePreset(preset),
                      ),
                    ],
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (presetStatus != null)
            Text(
              presetStatus!,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          const Text(
            'Saved on this device for reuse across photos.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
    ),
  );

  Widget _optimize() {
    final s = settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Color & detail',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        const Text(
          'Optional. Start with a preset or fine-tune the image. Panel estimate shows the six-ink conversion used for sending.',
        ),
        const SizedBox(height: 16),
        _presets(),
        const SizedBox(height: 20),
        DropdownButtonFormField<String>(
          key: ValueKey('profile-${s.colorProfile}'),
          initialValue: s.colorProfile,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Color rendering'),
          items: const [
            DropdownMenuItem(
              value: 'standard',
              child: Text('Standard · no enhancement'),
            ),
            DropdownMenuItem(
              value: 'balanced',
              child: Text('Reference panel · natural color'),
            ),
          ],
          onChanged: (v) => _change(
            s.copyWith(
              colorProfile: v,
              palette: RenderSettings.referencePalette,
            ),
          ),
        ),
        const SizedBox(height: 20),
        _slider(
          'Exposure',
          s.exposure,
          -2,
          2,
          (v) => _change(s.copyWith(exposure: v)),
        ),
        _slider(
          'Contrast',
          s.contrast,
          .5,
          1.8,
          (v) => _change(s.copyWith(contrast: v)),
        ),
        _slider(
          'Saturation',
          s.saturation,
          0,
          2,
          (v) => _change(s.copyWith(saturation: v)),
        ),
        _slider(
          'Midtones',
          s.gamma,
          .5,
          2,
          (v) => _change(s.copyWith(gamma: v)),
        ),
        _slider(
          'Warmth',
          s.warmth,
          -40,
          40,
          (v) => _change(s.copyWith(warmth: v)),
        ),
        _slider(
          'Sharpness',
          s.sharpness,
          0,
          2,
          (v) => _change(s.copyWith(sharpness: v)),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          key: ValueKey(s.ditherMethod),
          initialValue: s.ditherMethod,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Dither method'),
          menuMaxHeight: 420,
          items: [
            for (final option in DitherOption.values)
              DropdownMenuItem(
                value: option.id,
                child: Text(option.label, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) =>
              _change(s.copyWith(ditherMethod: v, dither: v != 'none')),
        ),
        const SizedBox(height: 8),
        Text(
          DitherOption.fromId(s.ditherMethod).description,
          style: const TextStyle(fontSize: 12, height: 1.5),
        ),
        const SizedBox(height: 16),
        const Text(
          'Reference colors use paperlesspaper’s camera measurements of a 13.3-inch Spectra 6 panel. They are a starting point, not a calibration of your Bigme. Lighting and firmware affect the result.',
          style: TextStyle(fontSize: 12, height: 1.5),
        ),
        TextButton(
          onPressed: () => _change(
            s.copyWith(
              colorProfile: 'standard',
              palette: RenderSettings.referencePalette,
              exposure: 0,
              contrast: 1,
              saturation: 1,
              gamma: 1,
              warmth: 0,
              sharpness: 0,
              dither: true,
              ditherMethod: 'floydSteinberg',
            ),
          ),
          child: const Text('Reset color & detail'),
        ),
      ],
    );
  }

  Widget _sendControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Send to your frame',
        style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 8),
      const Text(
        'Send a new copy to Uncategorized on the F13. Your original stays here, and a prepared backup is kept in Photos.',
      ),
      const SizedBox(height: 16),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xfff0f5f3),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          settings.colorProfile == 'standard'
              ? 'Ready to send with standard conversion. Adjustments and color optimization are optional.'
              : 'Ready to send with your color settings. You can revisit Adjust or Color & detail at any time.',
        ),
      ),
      const SizedBox(height: 16),
      ExpansionTile(
        key: ValueKey(device?['host'] ?? 'not-connected'),
        tilePadding: EdgeInsets.zero,
        initiallyExpanded: device == null,
        leading: Icon(
          device == null ? Icons.wifi_off : Icons.check_circle_outline,
        ),
        title: Text(
          device == null ? 'Connect your F13' : 'Bigme F13 connected',
        ),
        subtitle: Text(
          device == null
              ? 'Use the same Wi-Fi as your frame'
              : '${device!['host']} · Change connection',
        ),
        children: [
          if (connectionError != null) Text(connectionError!),
          TextField(
            controller: host,
            enabled: !busy && uploadedPath == null,
            decoration: const InputDecoration(labelText: 'Frame IP address'),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: busy || uploadedPath != null ? null : _find,
                icon: const Icon(Icons.search),
                label: const Text('Find my frame'),
              ),
              OutlinedButton(
                onPressed: busy || uploadedPath != null
                    ? null
                    : () => _work(
                        'Connecting...',
                        () => _connect(host.text.trim()),
                      ),
                child: const Text('Connect'),
              ),
            ],
          ),
          for (final match in matches)
            ListTile(
              title: Text('${match['host']}'),
              subtitle: Text('${match['serial']}'),
              trailing: TextButton(
                onPressed: busy
                    ? null
                    : () => _work(
                        'Connecting...',
                        () => _connect(match['host'] as String),
                      ),
                child: const Text('Use this frame'),
              ),
            ),
        ],
      ),
      const SizedBox(height: 20),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Show on frame now'),
        subtitle: const Text(
          'Pause the slideshow and display this photo after uploading.',
        ),
        value: showNow,
        onChanged: busy ? null : (v) => setState(() => showNow = v),
      ),
      if (!cipherReady && showNow)
        const Text(
          'Frame controls are unavailable. Restart the local helper and refresh this page.',
          style: TextStyle(fontSize: 12),
        ),
      if (uploadedPath != null && !complete)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text(
            'The photo is already saved on your frame. Retrying only requests the display refresh.',
          ),
        ),
    ],
  );

  Widget _image(double height) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Photo')),
              ButtonSegment(value: true, label: Text('Panel estimate')),
            ],
            selected: {panelPreview},
            onSelectionChanged: busy
                ? null
                : (v) {
                    setState(() {
                      panelPreview = v.single;
                      original = false;
                    });
                    _schedule();
                  },
          ),
          FilterChip(
            label: const Text('Compare original'),
            selected: original,
            onSelected: (v) => setState(() => original = v),
          ),
          Text(
            '${settings.width} × ${settings.height} px',
            style: const TextStyle(fontSize: 12),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Container(
        height: height,
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xff202826),
          borderRadius: BorderRadius.circular(16),
        ),
        child: InteractiveViewer(
          minScale: .5,
          maxScale: 8,
          child: Center(
            child: RepaintBoundary(
              // Replace the cached image layer after each completed render,
              // while keeping the InteractiveViewer's zoom and pan intact.
              key: ValueKey('preview-$previewRevision-$original'),
              child: Image.memory(
                key: const ValueKey('rendered-preview-image'),
                original ? widget.bytes : preview ?? widget.bytes,
                filterQuality: FilterQuality.high,
                isAntiAlias: true,
                fit: BoxFit.contain,
                // Keep the last preview visible until the replacement has a
                // decoded frame. Never reuse its cached paint layer.
                frameBuilder: (context, child, frame, synchronous) =>
                    frame != null || synchronous
                    ? child
                    : Image.memory(
                        original
                            ? widget.bytes
                            : previousPreview ?? widget.bytes,
                        filterQuality: FilterQuality.high,
                        fit: BoxFit.contain,
                      ),
                errorBuilder: (_, _, _) =>
                    const Text('Image preview unavailable'),
              ),
            ),
          ),
        ),
      ),
      if (updating) const LinearProgressIndicator(),
      const SizedBox(height: 8),
      Text(
        updating
            ? 'Updating image...'
            : panelPreview && !original
            ? 'Estimated ink appearance · Zoom to inspect the dither'
            : 'Scroll or pinch to zoom · Drag to pan',
        style: const TextStyle(fontSize: 12),
      ),
      if (widget.sourceNote != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(widget.sourceNote!, style: const TextStyle(fontSize: 12)),
        ),
    ],
  );

  Widget _success() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.check_circle_outline,
            size: 64,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 20),
          const Text(
            'Photo saved on your F13',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Text(
            showNow
                ? 'Display refresh requested. Check your frame for the new image.'
                : 'The photo is in the frame library, ready to use.',
          ),
          const SizedBox(height: 12),
          const Text('Your original is kept. A prepared backup is in Photos.'),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, FrameTransferResult(uploadedPath!)),
            child: const Text('View frame library'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(title: Text(widget.name, overflow: TextOverflow.ellipsis)),
      body: complete
          ? _success()
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      for (final item in const [
                        (1, 'Adjust', Icons.crop_rotate),
                        (2, 'Color & detail', Icons.tune),
                        (3, 'Send to frame', Icons.send_outlined),
                      ])
                        if (section == item.$1)
                          FilledButton.icon(
                            onPressed: busy || uploadedPath != null
                                ? null
                                : () => _go(item.$1),
                            icon: Icon(item.$3, size: 18),
                            label: Text(item.$2),
                          )
                        else
                          OutlinedButton.icon(
                            onPressed: busy || uploadedPath != null
                                ? null
                                : () => _go(item.$1),
                            icon: Icon(item.$3, size: 18),
                            label: Text(item.$2),
                          ),
                    ],
                  ),
                ),
                if (busy) const LinearProgressIndicator(),
                if (busy)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(activity),
                  ),
                if (error != null || notice != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    color: error != null
                        ? Theme.of(context).colorScheme.errorContainer
                        : Theme.of(context).colorScheme.primaryContainer,
                    child: SelectableText(error ?? notice!),
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final controls = AbsorbPointer(
                        absorbing: busy,
                        child: section == 1
                            ? _adjust()
                            : section == 2
                            ? KeyedSubtree(
                                key: ValueKey('color-controls-$presetRevision'),
                                child: _optimize(),
                              )
                            : _sendControls(),
                      );
                      if (box.maxWidth >= 1000) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(24),
                                child: _image(
                                  (box.maxHeight - 110).clamp(240, 1100),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: section == 2 ? 540 : 380,
                              child: Material(
                                color: Theme.of(context).colorScheme.surface,
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.all(24),
                                  child: controls,
                                ),
                              ),
                            ),
                          ],
                        );
                      }
                      return SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            _image(300),
                            const SizedBox(height: 24),
                            controls,
                          ],
                        ),
                      );
                    },
                  ),
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  color: Theme.of(context).colorScheme.surface,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: busy || uploadedPath != null
                            ? null
                            : _saveLocal,
                        icon: const Icon(Icons.copy_outlined),
                        label: const Text('Save copy'),
                      ),
                      if (section == 3)
                        FilledButton.icon(
                          key: const ValueKey('send-photo'),
                          onPressed: busy || device == null ? null : _send,
                          icon: const Icon(Icons.send_outlined),
                          label: Text(
                            uploadedPath != null
                                ? 'Retry display'
                                : showNow
                                ? 'Send & show on frame'
                                : 'Send to frame',
                          ),
                        ),
                      if (section != 3)
                        FilledButton.icon(
                          onPressed: busy ? null : () => _go(3),
                          icon: const Icon(Icons.send_outlined),
                          label: const Text('Ready to send'),
                        ),
                      TextButton(
                        onPressed: busy ? null : () => Navigator.pop(context),
                        child: const Text('Close photo'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    ),
  );
}
