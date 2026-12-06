import 'dart:convert';
import 'dart:io';

import 'package:bigme_studio/frame_bridge.dart';
import 'package:bigme_studio/frame_page.dart';
import 'package:bigme_studio/image_editor.dart';
import 'package:bigme_studio/library.dart';
import 'package:bigme_studio/sample_photo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class GalleryBridge extends FrameBridge {
  final calls = <(String, Map<String, dynamic>)>[];
  Map<String, dynamic> config = {
    'interval': 720,
    'order': 'random',
    'sdcardMode': 1,
  };
  @override
  Future<Map<String, dynamic>> status() async => {
    'device': {'host': '10.77.0.101', 'firmware': 'TEST'},
    'cipherReady': true,
  };
  @override
  Future<dynamic> call(
    String operation, [
    Map<String, dynamic> body = const {},
  ]) async {
    calls.add((operation, body));
    switch (operation) {
      case 'list':
        return body['dir'] == 'Portrait'
            ? {
                'files': ['photos/Portrait/bin/portrait_f13'],
                'dirs': <String>[],
              }
            : {
                'files': ['photos/uncategorized/bin/first_f13'],
                'dirs': ['Portrait'],
              };
      case 'config':
        return config;
      case 'image':
        return {
          'bytes': base64Encode(samplePhoto()),
          'format': 'image',
          'source': 'original',
        };
      case 'start':
        config = {
          'interval': body['interval'],
          'order': body['shuffle'] == true ? 'random' : 'sequential',
          'sdcardMode': 1,
        };
        return {'verified': true};
      case 'static':
        config['sdcardMode'] = 0;
        return {'verified': true};
      default:
        throw StateError('Unexpected operation $operation');
    }
  }
}

class DiscoveryBridge extends GalleryBridge {
  final List<Map<String, dynamic>> matches;
  DiscoveryBridge(this.matches);
  @override
  Future<Map<String, dynamic>> status() async => {
    'device': null,
    'cipherReady': true,
  };
  @override
  Future<dynamic> call(
    String operation, [
    Map<String, dynamic> body = const {},
  ]) async {
    if (operation == 'discover') {
      calls.add((operation, body));
      return {'devices': matches, 'checked': 254, 'limited': false};
    }
    if (operation == 'connect') {
      calls.add((operation, body));
      return matches.firstWhere((m) => m['host'] == body['host']);
    }
    return super.call(operation, body);
  }
}

class PauseBridge extends GalleryBridge {
  final bool failVerification;
  PauseBridge({required this.failVerification});
  @override
  Future<dynamic> call(
    String operation, [
    Map<String, dynamic> body = const {},
  ]) async {
    if (operation == 'stop') {
      calls.add((operation, body));
      if (failVerification) {
        throw StateError(
          'The pause command was sent, but the saved mode could not be verified. Refresh the frame settings before retrying.',
        );
      }
      return {
        'verified': true,
        'config': {'sdcardMode': 0, 'interval': null, 'order': null},
      };
    }
    return super.call(operation, body);
  }
}

class PartialDeleteBridge extends GalleryBridge {
  final files = [
    'photos/uncategorized/bin/first_f13',
    'photos/uncategorized/bin/second_f13',
  ];
  @override
  Future<dynamic> call(
    String operation, [
    Map<String, dynamic> body = const {},
  ]) async {
    if (operation == 'list') {
      calls.add((operation, body));
      return {'files': List.of(files), 'dirs': <String>[]};
    }
    if (operation == 'delete') {
      calls.add((operation, body));
      files.removeAt(0);
      throw StateError('Deletion incomplete: 1/2 photo removals verified.');
    }
    return super.call(operation, body);
  }
}

void main() {
  testWidgets(
    'partial deletion refreshes photos and selection while retaining the failure',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bridge = PartialDeleteBridge();
      addTearDown(bridge.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FramePage(
              library: Library(Directory.systemTemp),
              bridge: bridge,
              renderer: (_) async => samplePhoto(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Select folder photos'));
      await tester.tap(find.text('Select folder photos'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Delete selected'));
      await tester.tap(find.text('Delete selected'));
      await tester.pumpAndSettle();
      expect(bridge.calls.where((c) => c.$1 == 'delete'), isEmpty);
      await tester.tap(find.text('Delete permanently'));
      await tester.pumpAndSettle();
      expect(bridge.calls.where((c) => c.$1 == 'delete'), hasLength(1));
      expect(
        find.text('Deletion incomplete: 1/2 photo removals verified.'),
        findsOneWidget,
      );
      expect(find.text('Clear 1 selected'), findsOneWidget);
      expect(find.widgetWithText(CheckboxListTile, 'first_f13'), findsNothing);
      expect(
        find.widgetWithText(CheckboxListTile, 'second_f13'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  for (final width in [390.0, 1440.0]) {
    testWidgets('frame cards align and status spans the page at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bridge = GalleryBridge();
      addTearDown(bridge.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FramePage(
              library: Library(Directory.systemTemp),
              bridge: bridge,
              renderer: (_) async => samplePhoto(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      void checkLayout() {
        final connection = tester.getRect(
          find.byKey(const ValueKey('frame-connection')),
        );
        final mode = tester.getRect(find.byKey(const ValueKey('frame-mode')));
        final status = tester.getRect(
          find.byKey(const ValueKey('frame-status')),
        );
        expect(status.width, closeTo(width - 48, .1));
        expect(status.left, closeTo(connection.left, .1));
        if (width >= 900) {
          expect(mode.left, greaterThan(connection.right));
          expect(mode.top, closeTo(connection.top, .1));
          expect(mode.height, closeTo(connection.height, .1));
          expect(status.right, closeTo(mode.right, .1));
        } else {
          expect(mode.top, greaterThan(connection.bottom));
          expect(mode.width, closeTo(connection.width, .1));
        }
        expect(status.top, greaterThan(mode.bottom));
        final reconnect = tester.getRect(
          find.byKey(const ValueKey('frame-reconnect')),
        );
        final discover = tester.getRect(
          find.byKey(const ValueKey('frame-discover')),
        );
        final refresh = tester.getRect(
          find.byKey(const ValueKey('frame-refresh')),
        );
        expect(reconnect.left, closeTo(discover.left, .1));
        expect(discover.left, closeTo(refresh.left, .1));
        expect(discover.top, greaterThan(reconnect.bottom));
        expect(refresh.top, greaterThan(discover.bottom));
      }

      checkLayout();
      final staticMode = find.text('Single static image');
      await tester.ensureVisible(staticMode);
      await tester.tap(staticMode);
      await tester.pumpAndSettle();
      checkLayout();
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'slideshow periods send minutes and keep custom input available',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bridge = GalleryBridge();
      addTearDown(bridge.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FramePage(
              library: Library(Directory.systemTemp),
              bridge: bridge,
              renderer: (_) async => samplePhoto(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final photo = find.widgetWithText(CheckboxListTile, 'first_f13');
      await tester.ensureVisible(photo);
      await tester.tap(photo);
      await tester.pumpAndSettle();
      Future<void> choose(String label) async {
        final dropdown = find.byType(DropdownButtonFormField<int>);
        await tester.ensureVisible(dropdown);
        await tester.tap(dropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      Future<void> apply() async {
        final button = find.widgetWithText(FilledButton, 'Apply frame mode');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      for (final period in {
        'Half hour': 30,
        '12 hours': 720,
        '1 day': 1440,
        '1 week': 10080,
      }.entries) {
        final before = bridge.calls.where((c) => c.$1 == 'start').length;
        await choose(period.key);
        expect(bridge.calls.where((c) => c.$1 == 'start').length, before);
        expect(
          find.widgetWithText(TextField, 'Interval (minutes)'),
          findsNothing,
        );
        await apply();
        expect(
          bridge.calls.where((c) => c.$1 == 'start').last.$2['interval'],
          period.value,
        );
      }
      await choose('Custom');
      final custom = find.widgetWithText(TextField, 'Interval (minutes)');
      await tester.ensureVisible(custom);
      await tester.enterText(custom, '45');
      await apply();
      expect(
        bridge.calls.where((c) => c.$1 == 'start').last.$2['interval'],
        45,
      );
      expect(find.text('Custom'), findsOneWidget);
      final before = bridge.calls.where((c) => c.$1 == 'start').length;
      await tester.ensureVisible(custom);
      await tester.enterText(custom, '10081');
      await apply();
      expect(bridge.calls.where((c) => c.$1 == 'start').length, before);
      expect(
        find.textContaining('Choose an interval of 1-10080'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  for (final fail in [false, true]) {
    testWidgets(
      'pause updates the verified mode without a stale slideshow badge: failure=$fail',
      (tester) async {
        tester.view.physicalSize = const Size(1100, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final bridge = PauseBridge(failVerification: fail);
        addTearDown(bridge.close);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FramePage(
                library: Library(Directory.systemTemp),
                bridge: bridge,
                renderer: (_) async => samplePhoto(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('On frame: slideshow'), findsOneWidget);
        await tester.tap(find.text('Pause slideshow'));
        await tester.pumpAndSettle();
        expect(find.text('On frame: slideshow'), findsNothing);
        expect(bridge.calls.where((c) => c.$1 == 'stop').length, 1);
        expect(bridge.calls.where((c) => c.$1 == 'config').length, 1);
        if (fail) {
          expect(find.text('Current mode unknown'), findsOneWidget);
          expect(find.textContaining('could not be verified'), findsOneWidget);
        } else {
          expect(find.text('On frame: static image'), findsOneWidget);
          expect(
            find.text('Slideshow paused. The frame keeps its last image.'),
            findsOneWidget,
          );
          expect(
            find.textContaining('without interval/order settings'),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final count in [0, 1, 2]) {
    testWidgets(
      'network discovery handles $count identified frames without guessing',
      (tester) async {
        tester.view.physicalSize = const Size(1100, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final matches = List.generate(
          count,
          (i) => <String, dynamic>{
            'host': '192.168.7.${11 + i}',
            'serial': 'F13-TEST-$i',
            'firmware': 'TEST',
          },
        );
        final bridge = DiscoveryBridge(matches);
        addTearDown(bridge.close);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FramePage(
                library: Library(Directory.systemTemp),
                bridge: bridge,
                renderer: (_) async => samplePhoto(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Find my frame'));
        await tester.pumpAndSettle();
        expect(bridge.calls.where((c) => c.$1 == 'discover').length, 1);
        if (count == 0) {
          expect(find.textContaining('No awake F13 found'), findsOneWidget);
          expect(bridge.calls.where((c) => c.$1 == 'connect'), isEmpty);
        } else if (count == 1) {
          expect(
            find.textContaining('Found your F13 at 192.168.7.11'),
            findsOneWidget,
          );
          expect(
            bridge.calls.where((c) => c.$1 == 'connect').single.$2['host'],
            '192.168.7.11',
          );
        } else {
          expect(bridge.calls.where((c) => c.$1 == 'connect'), isEmpty);
          expect(
            find.text('More than one F13 found. Choose your frame:'),
            findsOneWidget,
          );
          final row = find.widgetWithText(ListTile, '192.168.7.12');
          await tester.tap(
            find.descendant(
              of: row,
              matching: find.widgetWithText(OutlinedButton, 'Connect'),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            bridge.calls.where((c) => c.$1 == 'connect').single.$2['host'],
            '192.168.7.12',
          );
        }
        expect(
          tester
              .widget<TextField>(
                find.widgetWithText(TextField, 'Frame IP address'),
              )
              .controller!
              .text,
          count == 0
              ? ''
              : count == 1
              ? '192.168.7.11'
              : '192.168.7.12',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final width in [390.0, 1440.0]) {
    testWidgets(
      'frame gallery opens photos and retains cross-folder selection at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final bridge = GalleryBridge();
        addTearDown(bridge.close);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FramePage(
                library: Library(Directory.systemTemp),
                bridge: bridge,
                renderer: (_) async => samplePhoto(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('On frame: slideshow'), findsOneWidget);
        final first = find.widgetWithText(CheckboxListTile, 'first_f13');
        await tester.ensureVisible(first);
        await tester.tap(first);
        await tester.pumpAndSettle();
        if (width < 900) {
          final folders = find.text('Folders on frame');
          await tester.ensureVisible(folders);
          await tester.tap(folders);
          await tester.pumpAndSettle();
        }
        final folder = find.widgetWithText(ListTile, 'Portrait');
        await tester.ensureVisible(folder);
        await tester.tap(folder);
        await tester.pumpAndSettle();
        final second = find.widgetWithText(CheckboxListTile, 'portrait_f13');
        await tester.ensureVisible(second);
        await tester.tap(second);
        await tester.pumpAndSettle();
        expect(find.text('Clear 2 selected'), findsOneWidget);
        final apply = find.widgetWithText(FilledButton, 'Apply frame mode');
        await tester.ensureVisible(apply);
        await tester.tap(apply);
        await tester.pumpAndSettle();
        expect(bridge.calls.where((c) => c.$1 == 'start').single.$2['paths'], [
          'photos/uncategorized/bin/first_f13',
          'photos/Portrait/bin/portrait_f13',
        ]);
        final clear = find.text('Clear 2 selected');
        await tester.ensureVisible(clear);
        await tester.tap(clear);
        await tester.pumpAndSettle();
        final image = find.byType(Image).first;
        await tester.ensureVisible(image);
        await tester.tap(image);
        await tester.pumpAndSettle();
        expect(find.byType(ImageEditor), findsOneWidget);
        expect(find.text('Send to your frame'), findsOneWidget);
        await tester.tap(find.text('Adjust'));
        await tester.pumpAndSettle();
        expect(find.text('Adjust your photo'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Frame library'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('crop selection is bounded and explicitly applied', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<Rect>(
                context: context,
                builder: (_) => CropDialog(
                  bytes: samplePhoto(),
                  turns: 0,
                  initial: const Rect.fromLTRB(0, 0, 1, 1),
                ),
              ),
              child: const Text('Crop'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Crop'));
    await tester.pumpAndSettle();
    expect(find.text('Apply crop'), findsOneWidget);
    await tester.tap(find.text('Apply crop'));
    await tester.pumpAndSettle();
    expect(find.byType(CropDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
