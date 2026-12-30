import 'package:flutter/material.dart';

/// Connector's logo as a status sign: its two rings linked when an app is
/// connected, apart when it isn't.
class LinkMark extends StatelessWidget {
  const LinkMark({
    super.key,
    required this.linked,
    this.color,
    this.height = 11,
  });

  final bool linked;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    // The words beside it say the same.
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size(height * 2.3, height),
        painter: _LinkPainter(
          linked: linked,
          color: color ?? Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _LinkPainter extends CustomPainter {
  const _LinkPainter({required this.linked, required this.color});

  final bool linked;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.height * (linked ? 0.3 : 0.2);
    final radius = (size.height - stroke) / 2;
    final apart = linked ? size.height * 0.72 : size.width - size.height;
    final middle = size.center(Offset.zero);
    final left = middle.translate(-apart / 2, 0);
    final right = middle.translate(apart / 2, 0);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = color;

    if (linked) {
      // As in the logo, the right ring lies over the left one, with a thin
      // gap around it.
      canvas.saveLayer(Offset.zero & size, Paint());
      canvas.drawCircle(left, radius, ring);
      canvas.drawCircle(
        right,
        size.height / 2 + size.height * 0.1,
        Paint()..blendMode = BlendMode.clear,
      );
      canvas.drawCircle(right, radius, ring);
      canvas.restore();
    } else {
      canvas.drawCircle(left, radius, ring);
      canvas.drawCircle(right, radius, ring);
    }
  }

  @override
  bool shouldRepaint(_LinkPainter old) =>
      old.linked != linked || old.color != color;
}
