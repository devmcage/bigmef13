import 'dart:io';

import 'package:bigme_studio/frame_page.dart';
import 'package:bigme_studio/library.dart';
import 'package:bigme_studio/sample_photo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'frame_gallery_test.dart' show GalleryBridge;

const first = 'photos/uncategorized/bin/first_f13';
const portrait = 'photos/Portrait/bin/portrait_f13';
const landscape = 'photos/Landscape/bin/landscape_f13';

class OrganizingBridge extends GalleryBridge {
  final folders = <String, List<String>>{
    '': [first],
    'Portrait': [portrait],
    'Landscape': [landscape],
  };
  List<String> playlist = [portrait, first];
  OrganizingBridge() {
    config = {'interval': 720, 'order': 'sequential', 'sdcardMode': 0};
  }
  Map<String, dynamic> inventory() => {
    'folders': folders.keys.toList(),
    'files': [
      for (final e in folders.entries)
        for (final path in e.value) {'path': path, 'folder': e.key},
    ],
  };
  @override
  Future<dynamic> call(
    String op, [
    Map<String, dynamic> body = const {},
  ]) async {
    if (op == 'folder') {
      calls.add((op, body));
      final name = body['name'] as String;
      final action = body['action'];
      final target = action == 'remove'
          ? ''
          : action == 'rename'
          ? body['newName'] as String
          : name;
      if (action == 'create') folders[name] = [];
      if (action == 'rename') folders[target] = folders.remove(name)!;
      if (action == 'remove') folders.remove(name);
      return {'verified': true, 'folder': target, 'config': config};
    }
    if (![
      'list',
      'inventory',
      'playlist',
      'save-playlist',
      'move',
    ].contains(op)) {
      return super.call(op, body);
    }
    calls.add((op, body));
    switch (op) {
      case 'list':
        return {
          'files': List.of(folders[body['dir'] ?? '']!),
          'dirs': body['dir'] == ''
              ? folders.keys.where((v) => v.isNotEmpty).toList()
              : <String>[],
        };
      case 'inventory':
        return inventory();
      case 'playlist':
        return {
          ...inventory(),
          'paths': List.of(playlist),
          'config': Map.of(config),
          'exists': true,
        };
      case 'save-playlist':
        playlist = List<String>.from(body['paths'] as List);
        config = {
          'interval': body['interval'],
          'order': body['shuffle'] == true ? 'random' : 'sequential',
          'sdcardMode': body['playing'] == true ? 1 : 0,
        };
        return {
          'verified': true,
          'paths': List.of(playlist),
          'config': Map.of(config),
        };
      case 'move':
        final destination = body['destination'] as String;
        final changes = <Map<String, String>>[];
        for (final path in List<String>.from(body['paths'] as List)) {
          for (final entries in folders.values) {
            entries.remove(path);
          }
          final target =
              'photos/${destination.isEmpty ? 'uncategorized' : destination}/bin/${path.split('/').last}';
          folders[destination]!.add(target);
          changes.add({'from': path, 'to': target});
        }
        return {
          'verified': true,
          'moved': changes,
          'config': Map.of(config),
          'playlistUpdated': true,
        };
    }
  }
}

Future<OrganizingBridge> openPage(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final bridge = OrganizingBridge();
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
  return bridge;
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final width in [390.0, 1440.0]) {
    testWidgets('frame folder management and Photos root at $width', (
      tester,
    ) async {
      final bridge = await openPage(tester, width);
      if (width < 900) await tapVisible(tester, find.text('Folders on frame'));
      await tapVisible(tester, find.text('Portrait').first);
      await tapVisible(tester, find.byKey(const ValueKey('frame-photos-root')));
      expect(bridge.calls.where((c) => c.$1 == 'list').last.$2['dir'], '');
      await tapVisible(tester, find.text('Manage folders'));
      await tapVisible(tester, find.text('Create folder'));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Folder name'),
        'Holiday',
      );
      await tapVisible(tester, find.text('Save'));
      expect(bridge.folders.containsKey('Holiday'), true);
      await tapVisible(tester, find.byTooltip('Rename Holiday'));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Folder name'),
        'Family',
      );
      await tapVisible(tester, find.text('Save'));
      expect(bridge.folders.containsKey('Family'), true);
      await tapVisible(tester, find.byTooltip('Remove Family'));
      await tapVisible(tester, find.text('Remove permanently'));
      expect(find.text('Type the exact folder name.'), findsOneWidget);
      expect(
        bridge.calls.where(
          (c) => c.$1 == 'folder' && c.$2['action'] == 'remove',
        ),
        isEmpty,
      );
      await tester.enterText(find.byType(TextFormField), 'Family');
      await tapVisible(tester, find.text('Remove permanently'));
      expect(bridge.folders.containsKey('Family'), false);
      expect(
        bridge.calls
            .where((c) => c.$1 == 'folder')
            .every((c) => c.$2['confirm'] == true),
        true,
      );
      await tapVisible(tester, find.text('Done'));
      expect(tester.takeException(), isNull);
    });
  }
  for (final width in [390.0, 1440.0]) {
    testWidgets(
      'selected frame photos move only after choosing a destination at $width',
      (tester) async {
        final bridge = await openPage(tester, width);
        expect(find.text('Move to folder'), findsNothing);
        await tapVisible(
          tester,
          find.widgetWithText(CheckboxListTile, 'first_f13'),
        );
        await tapVisible(tester, find.text('Move to folder'));
        expect(find.text('Destination folder'), findsOneWidget);
        await tapVisible(tester, find.text('Cancel'));
        expect(bridge.calls.where((c) => c.$1 == 'move'), isEmpty);
        await tapVisible(tester, find.text('Move to folder'));
        await tapVisible(tester, find.text('Move photos'));
        final move = bridge.calls.where((c) => c.$1 == 'move').single;
        expect(move.$2['paths'], [first]);
        expect(move.$2['destination'], 'Portrait');
        expect(move.$2['confirm'], true);
        expect(
          find.textContaining('1 photo moved to Portrait and verified.'),
          findsOneWidget,
        );
        expect(bridge.folders[''], isEmpty);
        expect(
          bridge.folders['Portrait'],
          contains('photos/Portrait/bin/first_f13'),
        );
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'playlist loads saved order, supports cancel, reorder, remove and add at $width',
      (tester) async {
        final bridge = await openPage(tester, width);
        await tapVisible(tester, find.text('Slideshow playlist'));
        expect(find.text('1. portrait_f13'), findsOneWidget);
        expect(find.text('2. first_f13'), findsOneWidget);
        await tapVisible(tester, find.byTooltip('Playlist photo 2 actions'));
        await tapVisible(tester, find.text('Move up'));
        expect(find.text('1. first_f13'), findsOneWidget);
        await tapVisible(tester, find.text('Cancel'));
        expect(bridge.calls.where((c) => c.$1 == 'save-playlist'), isEmpty);
        expect(bridge.playlist, [portrait, first]);
        await tapVisible(tester, find.text('Slideshow playlist'));
        await tapVisible(tester, find.byTooltip('Playlist photo 2 actions'));
        await tapVisible(tester, find.text('Move up'));
        await tapVisible(tester, find.byTooltip('Playlist photo 2 actions'));
        await tapVisible(tester, find.text('Remove from playlist'));
        await tapVisible(tester, find.text('Add photos'));
        await tapVisible(
          tester,
          find.widgetWithText(CheckboxListTile, 'landscape_f13'),
        );
        await tapVisible(tester, find.text('Add 1 photo'));
        expect(find.text('2. landscape_f13'), findsOneWidget);
        await tapVisible(tester, find.text('Save playlist'));
        final save = bridge.calls.where((c) => c.$1 == 'save-playlist').single;
        expect(save.$2['paths'], [first, landscape]);
        expect(save.$2['expectedPaths'], [portrait, first]);
        expect(save.$2['playing'], false);
        expect(save.$2['interval'], 720);
        expect(save.$2['confirm'], true);
        expect(
          find.textContaining('Playlist saved and verified on the frame.'),
          findsOneWidget,
        );
        expect(bridge.config['sdcardMode'], 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
