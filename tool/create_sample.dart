import 'dart:io';
import 'package:bigme_studio/sample_photo.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) throw ArgumentError('Provide an output PNG path.');
  final file = File(arguments.single);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(samplePhoto(), flush: true);
}
