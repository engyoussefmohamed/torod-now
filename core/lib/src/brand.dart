import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// The moving box. A drawn stand-in until the original logo file arrives.
class TorodMark extends StatelessWidget {
  const TorodMark({this.size = 40, this.color = Brand.red, super.key});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(size * 1.4, size), painter: _BoxPainter(color));
}

class _BoxPainter extends CustomPainter {
  const _BoxPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 140 x 100 grid.
    canvas.scale(size.width / 140, size.height / 100);
    final fill = Paint()..color = color;
    Path shape(List<Offset> points) => Path()..addPolygon(points, true);
    canvas
      ..drawPath(shape(const [Offset(92, 4), Offset(134, 22), Offset(92, 42), Offset(50, 22)]), fill)
      ..drawPath(shape(const [Offset(47, 29), Offset(88, 49), Offset(88, 97), Offset(47, 76)]), fill)
      ..drawPath(shape(const [Offset(96, 49), Offset(137, 29), Offset(137, 76), Offset(96, 97)]), fill);
    final streak = Paint()
      ..color = color
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(const Offset(16, 36), const Offset(38, 36), streak)
      ..drawLine(const Offset(4, 53), const Offset(38, 53), streak)
      ..drawLine(const Offset(22, 70), const Offset(38, 70), streak);
  }

  @override
  bool shouldRepaint(_BoxPainter old) => old.color != color;
}

class TorodLogo extends StatelessWidget {
  const TorodLogo({this.height = 32, super.key});

  final double height;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: height * 0.62,
      height: 1.1,
      fontWeight: FontWeight.w700,
      color: Brand.navy,
    );
    return Semantics(
      label: 'Torod Now',
      excludeSemantics: true,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: height * 0.25,
          children: [
            TorodMark(size: height),
            Text.rich(
              TextSpan(
                text: 'TOROD ',
                children: [
                  TextSpan(
                    text: 'NOW',
                    style: style.copyWith(color: Brand.red),
                  ),
                ],
              ),
              style: style,
            ),
          ],
        ),
      ),
    );
  }
}
