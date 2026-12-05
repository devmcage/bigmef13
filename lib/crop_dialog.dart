import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

class CropDialog extends StatefulWidget {
  final Uint8List bytes;
  final int turns;
  final Rect initial;
  const CropDialog({
    super.key,
    required this.bytes,
    required this.turns,
    required this.initial,
  });
  @override
  State<CropDialog> createState() => _CropDialogState();
}

class _CropDialogState extends State<CropDialog> {
  late Rect crop = widget.initial;
  Offset? start;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Crop photo'),
    content: SizedBox(
      width: 680,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Drag a rectangle over the area you want to keep.'),
          const SizedBox(height: 16),
          Flexible(
            child: FittedBox(
              fit: BoxFit.contain,
              child: Stack(
                children: [
                  RotatedBox(
                    quarterTurns: widget.turns,
                    child: Image.memory(
                      widget.bytes,
                      width: 640,
                      fit: BoxFit.contain,
                    ),
                  ),
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, bounds) => GestureDetector(
                        onPanStart: (d) {
                          start = Offset(
                            (d.localPosition.dx / bounds.maxWidth).clamp(0, 1),
                            (d.localPosition.dy / bounds.maxHeight).clamp(0, 1),
                          );
                        },
                        onPanUpdate: (d) {
                          final end = Offset(
                            (d.localPosition.dx / bounds.maxWidth).clamp(0, 1),
                            (d.localPosition.dy / bounds.maxHeight).clamp(0, 1),
                          );
                          if (start != null) {
                            setState(() {
                              crop = Rect.fromPoints(start!, end);
                            });
                          }
                        },
                        child: CustomPaint(painter: _CropPainter(crop)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => setState(() {
          crop = const Rect.fromLTRB(0, 0, 1, 1);
        }),
        child: const Text('Reset crop'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: crop.width < .01 || crop.height < .01
            ? null
            : () => Navigator.pop(context, crop),
        child: const Text('Apply crop'),
      ),
    ],
  );
}

class _CropPainter extends CustomPainter {
  final Rect crop;
  _CropPainter(this.crop);
  @override
  void paint(Canvas canvas, Size size) {
    final area = Rect.fromLTRB(
      crop.left * size.width,
      crop.top * size.height,
      crop.right * size.width,
      crop.bottom * size.height,
    );
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(area);
    canvas.drawPath(mask, Paint()..color = const Color(0x99000000));
    canvas.drawRect(
      area,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    for (final t in [1 / 3, 2 / 3]) {
      final paint = Paint()
        ..color = Colors.white54
        ..strokeWidth = 1;
      canvas.drawLine(
        Offset(area.left + area.width * t, area.top),
        Offset(area.left + area.width * t, area.bottom),
        paint,
      );
      canvas.drawLine(
        Offset(area.left, area.top + area.height * t),
        Offset(area.right, area.top + area.height * t),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_CropPainter oldDelegate) => oldDelegate.crop != crop;
}
