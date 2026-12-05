import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'package:bigme_studio/models.dart';
import 'package:bigme_studio/processing.dart';

@JS('self')
external web.DedicatedWorkerGlobalScope get scope;

void main() {
  scope.onmessage = ((web.MessageEvent event) {
    try {
      final message =
          jsonDecode((event.data as JSString).toDart) as Map<String, dynamic>;
      final png = renderPhoto(
        RenderRequest(
          base64Decode(message['bytes'] as String),
          RenderSettings.fromJson(message['settings'] as Map<String, dynamic>),
          packedF13: message['packedF13'] == true,
          decodePanel: message['decodePanel'] == true,
          packOnly: message['packOnly'] == true,
          jpeg: message['jpeg'] == true,
        ),
      );
      scope.postMessage(jsonEncode({'png': base64Encode(png)}).toJS);
    } catch (e) {
      scope.postMessage(jsonEncode({'error': '$e'}).toJS);
    }
  }).toJS;
}
