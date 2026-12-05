import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'processing.dart';

Future<Uint8List> renderAsync(RenderRequest request) async {
  final worker = web.Worker(
    Uri.base.resolve('renderer_worker.js').toString().toJS,
  );
  final result = Completer<Uint8List>();
  worker.onmessage = ((web.MessageEvent event) {
    try {
      final message =
          jsonDecode((event.data as JSString).toDart) as Map<String, dynamic>;
      if (message['error'] != null) {
        result.completeError(StateError(message['error'] as String));
      } else {
        result.complete(base64Decode(message['png'] as String));
      }
    } catch (e, stack) {
      if (!result.isCompleted) result.completeError(e, stack);
    }
  }).toJS;
  worker.onerror = ((web.Event event) {
    if (!result.isCompleted) {
      result.completeError(
        StateError(
          'Image worker could not run. Build renderer_worker.js and serve the app over localhost.',
        ),
      );
    }
  }).toJS;
  try {
    worker.postMessage(
      jsonEncode({
        'bytes': base64Encode(request.bytes),
        'settings': request.settings.toJson(),
        'packedF13': request.packedF13,
        'decodePanel': request.decodePanel,
        'packOnly': request.packOnly,
        'jpeg': request.jpeg,
      }).toJS,
    );
    return await result.future.timeout(const Duration(minutes: 2));
  } finally {
    worker.terminate();
  }
}
