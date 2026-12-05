import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Local helper owns the LAN socket. Browser builds use the same origin.
class FrameBridge {
  final http.Client client;
  FrameBridge({http.Client? client}) : client = client ?? http.Client();
  Future<void> _queue = Future.value();
  late final Uri base = kIsWeb
      ? Uri.base.resolve('/api/frame/')
      : Uri.parse('http://127.0.0.1:8787/api/frame/');
  String? _token;
  Future<Map<String, dynamic>> status() async {
    final value = _decode(
      await client
          .get(base.resolve('status'))
          .timeout(const Duration(seconds: 5)),
    );
    _token = value['token'] as String;
    return value;
  }

  Future<dynamic> call(
    String operation, [
    Map<String, dynamic> body = const {},
  ]) {
    final result = _queue.then((_) => _call(operation, body));
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<dynamic> _call(String operation, Map<String, dynamic> body) async {
    if (_token == null) await status();
    return _decode(
      await client
          .post(
            base.resolve(operation),
            headers: {
              'Content-Type': 'application/json',
              'X-Bigme-Token': _token!,
            },
            body: jsonEncode(body),
          )
          .timeout(
            operation == 'move'
                ? const Duration(minutes: 20)
                : const Duration(minutes: 3),
          ),
    )['result'];
  }

  Map<String, dynamic> _decode(http.Response response) {
    Map<String, dynamic> value;
    try {
      value = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw StateError(
        'The local frame helper is unavailable. Start the updated bundle with node serve.mjs.',
      );
    }
    if (response.statusCode != 200) {
      throw StateError(value['error'] as String? ?? 'Frame request failed.');
    }
    return value;
  }

  void close() => client.close();
}
