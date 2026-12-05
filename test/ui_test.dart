import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:bigme_studio/frame_bridge.dart';
import 'package:bigme_studio/library.dart';
import 'package:bigme_studio/main.dart';
import 'package:bigme_studio/models.dart';
import 'package:bigme_studio/processing.dart';
import 'package:bigme_studio/photo_workflow.dart';
import 'package:bigme_studio/dither_options.dart';
import 'package:bigme_studio/sample_photo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;

class WorkflowLibrary extends Library {
  final data = <String, Uint8List>{};
  WorkflowLibrary() : super(Directory.systemTemp) {
    final original = Photo(
      id: 'original',
      name: 'Holiday.png',
      file: 'source.png',
      imported: DateTime(2026),
    );
    photos.add(original);
    data[original.id] = samplePhoto();
  }
  @override
  Future<Uint8List> readPhoto(Photo photo) async => data[photo.id]!;
  @override
  Future<Photo> importBytes(Uint8List bytes, String name) async {
    final photo = Photo(
      id: 'copy-${photos.length}',
      name: name,
      file: name,
      imported: DateTime(2026),
    );
    photos.add(photo);
    data[photo.id] = bytes;
    return photo;
  }

  @override
  Future<void> save() async {
    notifyListeners();
  }
}

class WorkflowBridge extends FrameBridge {
  final calls = <(String, Map<String, dynamic>)>[];
  final bool failFirstDisplay;
  int displays = 0;
  String? uploaded;
  WorkflowBridge({this.failFirstDisplay = false});
  @override
  Future<Map<String, dynamic>> status() async => {
    'device': {
      'host': '10.77.0.93',
      'serial': 'F13-TEST',
      'firmware': 'TEST',
    },
    'cipherReady': true,
  };
  @override
  Future<dynamic> call(
    String op, [
    Map<String, dynamic> body = const {},
  ]) async {
    calls.add((op, body));
    switch (op) {
      case 'list':
        return {
          'files': uploaded == null ? <String>[] : [uploaded!],
          'dirs': <String>[],
        };
      case 'config':
        return {'interval': 720, 'order': 'random', 'sdcardMode': 1};
      case 'image':
        return {
          'bytes': base64Encode(samplePhoto()),
          'format': 'image',
          'source': 'original',
        };
      case 'upload':
        uploaded = 'photos/uncategorized/bin/new_postprocessed_f13';
        return {'verified': true, 'path': uploaded};
      case 'static':
        displays++;
        if (failFirstDisplay && displays == 1) {
          throw StateError('Refresh unavailable');
        }
        return {'verified': true};
      default:
        throw StateError('Unexpected $op');
    }
  }
}

void main() {
  testWidgets('research dither modes can be selected on a narrow color panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bridge = WorkflowBridge();
    addTearDown(bridge.close);
    final renders = <RenderRequest>[];
    final presetLibrary = WorkflowLibrary();
    await tester.pumpWidget(
      MaterialApp(
        home: ImageEditor(
          library: presetLibrary,
          bytes: samplePhoto(),
          name: 'Portrait.png',
          frameBridge: bridge,
          renderer: (r) async {
            renders.add(r);
            return samplePhoto();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Color & detail').first);
    await tester.pumpAndSettle();
    final profileMenu = find.byKey(const ValueKey('profile-standard'));
    await tester.ensureVisible(profileMenu);
    await tester.tap(profileMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reference panel · natural color').last);
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('floydSteinberg'));
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text(DitherOption.fromId('floydLabRgb').label).last);
    await tester.pumpAndSettle();
    expect(renders.last.settings.ditherMethod, 'floydLabRgb');
    expect(renders.last.settings.colorProfile, 'balanced');
    expect(renders.last.settings.dither, true);
    expect(
      find.text(DitherOption.fromId('floydLabRgb').description),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('save-color-preset')));
    await tester.tap(find.byKey(const ValueKey('save-color-preset')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('preset-name')),
      'Dropdown settings',
    );
    await tester.tap(find.byKey(const ValueKey('confirm-save-preset')));
    await tester.pumpAndSettle();
    final stored = ColorPreset.fromJson(
      jsonDecode(jsonEncode(presetLibrary.colorPresets.single.toJson()))
          as Map<String, dynamic>,
    );
    expect(stored.settings.colorProfile, 'balanced');
    expect(stored.settings.ditherMethod, 'floydLabRgb');
    final reset = find.text('Reset color & detail');
    await tester.ensureVisible(reset);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(renders.last.settings.colorProfile, 'standard');
    expect(renders.last.settings.ditherMethod, 'floydSteinberg');
    final chip = find.byKey(ValueKey('color-preset-${stored.id}'));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(renders.last.settings.colorProfile, 'balanced');
    expect(renders.last.settings.ditherMethod, 'floydLabRgb');
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const ValueKey('profile-balanced')),
          )
          .initialValue,
      'balanced',
    );
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const ValueKey('floydLabRgb')),
          )
          .initialValue,
      'floydLabRgb',
    );
  });
  for (final width in [390.0, 1600.0]) {
    testWidgets('color presets save and apply across photos at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lib = WorkflowLibrary(), bridge = WorkflowBridge();
      addTearDown(bridge.close);
      final renders = <RenderRequest>[];
      const presetName =
          'My portrait preset for warm indoor and evening photographs';
      Widget editor(RenderSettings settings) => MaterialApp(
        home: ImageEditor(
          library: lib,
          bytes: samplePhoto(),
          name: 'Portrait.png',
          initialSettings: settings,
          frameBridge: bridge,
          renderer: (request) async {
            renders.add(request);
            return samplePhoto();
          },
        ),
      );
      await tester.pumpWidget(
        editor(
          const RenderSettings(
            exposure: .6,
            warmth: 7,
            sharpness: .35,
            colorProfile: 'balanced',
            ditherMethod: 'floydLabRgb',
            rotation: 1,
            cropLeft: .2,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Color & detail').first);
      await tester.pumpAndSettle();
      expect(find.text('Presets'), findsOneWidget);
      if (width >= 1000) {
        final positions = [
          'Natural / portraits',
          'Artwork / text',
          'Lift shadows',
        ].map((label) => tester.getTopLeft(find.text(label)).dy).toList();
        expect(positions[1], closeTo(positions[0], 1));
        expect(positions[2], closeTo(positions[0], 1));
        expect(
          tester
              .getSize(find.byKey(const ValueKey('color-presets-card')))
              .width,
          greaterThan(450),
        );
      }
      await tester.ensureVisible(
        find.byKey(const ValueKey('save-color-preset')),
      );
      await tester.tap(find.byKey(const ValueKey('save-color-preset')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-save-preset')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a name for your preset.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('preset-name')),
        presetName,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-save-preset')));
      await tester.pumpAndSettle();
      expect(lib.colorPresets.single.name, presetName);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        editor(
          const RenderSettings(
            width: 1200,
            height: 1600,
            rotation: 3,
            cropTop: .15,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Color & detail').first);
      await tester.pumpAndSettle();
      final saved = find.byKey(
        ValueKey('color-preset-${lib.colorPresets.single.id}'),
      );
      await tester.ensureVisible(saved);
      await tester.tap(saved);
      await tester.pumpAndSettle();
      expect(renders.last.settings.exposure, .6);
      expect(renders.last.settings.warmth, 7);
      expect(renders.last.settings.sharpness, .35);
      expect(renders.last.settings.ditherMethod, 'floydLabRgb');
      expect(
        tester
            .widgetList<Slider>(find.byType(Slider))
            .map((slider) => slider.value)
            .toList(),
        [.6, 1, 1, 1, 7, .35],
      );
      expect(find.text('Applied: $presetName'), findsOneWidget);
      expect(renders.last.settings.rotation, 3);
      expect(renders.last.settings.cropTop, .15);
      expect(renders.last.settings.cropLeft, 0);
      expect(
        (renders.last.settings.width, renders.last.settings.height),
        (1200, 1600),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('save-color-preset')),
      );
      await tester.tap(find.byKey(const ValueKey('save-color-preset')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('preset-name')),
        presetName.toUpperCase(),
      );
      await tester.tap(find.byKey(const ValueKey('confirm-save-preset')));
      await tester.pumpAndSettle();
      expect(
        find.text('That name is already in use. Choose another.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(lib.colorPresets.length, 1);
      await tester.ensureVisible(saved);
      await tester.tap(find.byTooltip('Delete $presetName'));
      await tester.pumpAndSettle();
      expect(lib.colorPresets, isEmpty);
      expect(bridge.calls, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'latest preview replaces its paint layer without compare and preserves zoom state',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bridge = WorkflowBridge();
      addTearDown(bridge.close);
      final first = Completer<Uint8List>();
      final stale = Uint8List.fromList(
        img.encodePng(img.Image(width: 20, height: 20)),
      );
      final freshImage = img.Image(width: 32, height: 32);
      img.fill(freshImage, color: img.ColorRgb8(255, 0, 0));
      final fresh = Uint8List.fromList(img.encodePng(freshImage));
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ImageEditor(
            library: WorkflowLibrary(),
            bytes: samplePhoto(),
            name: 'Portrait.png',
            frameBridge: bridge,
            renderer: (_) async => ++calls == 1 ? first.future : fresh,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(calls, 1);
      await tester.tap(find.text('Color & detail').first);
      await tester.pump();
      final zoomState = tester.state(find.byType(InteractiveViewer));
      await tester.tap(find.text('Natural / portraits'));
      await tester.pump(const Duration(milliseconds: 350));
      first.complete(stale);
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(
        find.byKey(const ValueKey('rendered-preview-image')),
      );
      expect((image.image as MemoryImage).bytes, fresh);
      expect(image.filterQuality, FilterQuality.high);
      expect(find.byKey(const ValueKey('preview-2-false')), findsOneWidget);
      expect(tester.state(find.byType(InteractiveViewer)), same(zoomState));
      expect(calls, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Save copy keeps full-color edits locally without sending', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final lib = WorkflowLibrary(), bridge = WorkflowBridge();
    addTearDown(bridge.close);
    final renders = <RenderRequest>[];
    await tester.pumpWidget(
      StudioApp(
        initialLibrary: lib,
        frameBridge: bridge,
        renderer: (r) async {
          renders.add(r);
          return samplePhoto();
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('photo-original')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Adjust'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rotate right'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save copy'));
    await tester.pumpAndSettle();
    expect(lib.photos.length, 2);
    expect(lib.photos.last.name, contains('_edited_'));
    expect(lib.photos.last.sourceId, 'original');
    expect(lib.photos.last.recipe!.quantize, false);
    expect(lib.photos.last.recipe!.rotation, 1);
    expect(renders.last.settings.quantize, false);
    expect(bridge.calls.where((c) => c.$1 == 'upload'), isEmpty);
    expect(await lib.readPhoto(lib.photos.first), samplePhoto());
    expect(tester.takeException(), isNull);
  });
  for (final width in [390.0, 1440.0]) {
    testWidgets(
      'one workflow adjusts, optimizes and sends an original to F13 at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final lib = WorkflowLibrary(), bridge = WorkflowBridge();
        addTearDown(bridge.close);
        final renders = <RenderRequest>[];
        final continuous = Uint8List.fromList(
          img.encodePng(img.Image(width: 16, height: 16)),
        );
        await tester.pumpWidget(
          StudioApp(
            initialLibrary: lib,
            frameBridge: bridge,
            renderer: (r) async {
              renders.add(r);
              return r.packOnly
                  ? Uint8List.fromList(List.filled(960000, 0x11))
                  : !r.settings.quantize
                  ? continuous
                  : samplePhoto();
            },
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('New playlist'), findsNothing);
        expect(find.text('Local preview'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('photo-original')));
        await tester.pumpAndSettle();
        expect(find.text('Send to your frame'), findsOneWidget);
        expect(find.text('1. Upload photo'), findsNothing);
        await tester.tap(find.text('Adjust'));
        await tester.pumpAndSettle();
        expect(find.text('Adjust your photo'), findsOneWidget);
        await tester.tap(find.text('Color & detail').first);
        await tester.pumpAndSettle();
        expect(find.text('Color & detail'), findsNWidgets(2));
        expect(find.text('Sharpness'), findsOneWidget);
        expect(bridge.calls.where((c) => c.$1 == 'upload'), isEmpty);
        await tester.tap(find.text('Ready to send'));
        await tester.pumpAndSettle();
        final send = find.text('Send & show on frame');
        await tester.ensureVisible(send);
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(find.text('Photo saved on your F13'), findsOneWidget);
        final upload = bridge.calls.where((c) => c.$1 == 'upload').single;
        expect(upload.$2['copy'], true);
        expect(upload.$2['processed'], true);
        expect(upload.$2['confirm'], true);
        expect(base64Decode(upload.$2['bytes'] as String).length, 960000);
        expect(
          bridge.calls.where((c) => c.$1 == 'static').single.$2['path'],
          bridge.uploaded,
        );
        expect(renders.where((r) => r.packOnly).single.bytes, samplePhoto());
        expect(renders.where((r) => r.jpeg).length, 2);
        expect(
          renders
              .where((r) => r.jpeg)
              .every((r) => listEquals(r.bytes, continuous)),
          true,
        );
        expect(lib.photos.length, 2);
        expect(lib.photos.last.sourceId, 'original');
        expect(lib.photos.last.recipe, isNotNull);
        expect(await lib.readPhoto(lib.photos.first), samplePhoto());
        await tester.tap(find.text('View frame library'));
        await tester.pumpAndSettle();
        expect(find.text('Frame library'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'a photo can be sent without adjustments or optimization, with display left unchanged',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lib = WorkflowLibrary(), bridge = WorkflowBridge();
      addTearDown(bridge.close);
      final renders = <RenderRequest>[];
      await tester.pumpWidget(
        StudioApp(
          initialLibrary: lib,
          frameBridge: bridge,
          renderer: (r) async {
            renders.add(r);
            return r.packOnly ? Uint8List(960000) : samplePhoto();
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Upload photo'), findsNothing);
      expect(find.text('Import photo'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('photo-original')));
      await tester.pumpAndSettle();
      expect(find.text('Send to your frame'), findsOneWidget);
      final toggle = find.byType(SwitchListTile);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final send = find.byKey(const ValueKey('send-photo'));
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.text('Photo saved on your F13'), findsOneWidget);
      expect(bridge.calls.where((c) => c.$1 == 'upload').length, 1);
      expect(bridge.calls.where((c) => c.$1 == 'static'), isEmpty);
      expect(
        renders.every(
          (r) =>
              r.settings.colorProfile == 'standard' &&
              r.settings.sharpness == 0 &&
              r.settings.exposure == 0,
        ),
        true,
      );
      expect(await lib.readPhoto(lib.photos.first), samplePhoto());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'retrying a display failure does not upload or save a second copy',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lib = WorkflowLibrary(),
          bridge = WorkflowBridge(failFirstDisplay: true);
      addTearDown(bridge.close);
      await tester.pumpWidget(
        StudioApp(
          initialLibrary: lib,
          frameBridge: bridge,
          renderer: (r) async => r.packOnly ? Uint8List(960000) : samplePhoto(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('photo-original')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Color & detail').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ready to send'));
      await tester.pumpAndSettle();
      final send = find.text('Send & show on frame');
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Your photo is saved on the frame'),
        findsOneWidget,
      );
      final retry = find.text('Retry display');
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(find.text('Photo saved on your F13'), findsOneWidget);
      expect(bridge.calls.where((c) => c.$1 == 'upload').length, 1);
      expect(bridge.displays, 2);
      expect(lib.photos.length, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
