import 'package:flutter/foundation.dart';

import 'processing.dart';

Future<Uint8List> renderAsync(RenderRequest request) =>
    compute(renderPhoto, request);
