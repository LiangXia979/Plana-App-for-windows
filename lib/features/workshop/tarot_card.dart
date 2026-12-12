import 'dart:math' as math;
import 'package:flutter/material.dart';

class TarotCard extends StatelessWidget {
  const TarotCard({
    super.key,
    this.index = 0,
    required this.title,
    required this.materials,
    required this.selected,
    required this.onTap,
  });
  static const aspect = 771 / 1276;
  static const palettes = [
    (Color(0xff172941), Color(0xffe6cfa0)),
    (Color(0xff36283e), Color(0xffebc5c1)),
    (Color(0xff14353c), Color(0xffbcdfd1)),
  ];
  final int index;
  final String title;
  final List<String> materials;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (paper, foil) = palettes[index % palettes.length];
    // The original engraving uses red=215 for solid gold and red=0 for black.
    // Remap those endpoints while retaining antialiasing and the original alpha.
    final tint = ColorFilter.matrix([
      for (final (a, b) in [
        (paper.r, foil.r),
        (paper.g, foil.g),
        (paper.b, foil.b),
      ]) ...[(b - a) * 255 / 215, 0.0, 0.0, 0.0, a * 255],
      0,
      0,
      0,
      1,
      0,
    ]);
    return Semantics(
      button: true,
      selected: selected,
      label: selected ? '$title，${materials.join('、')}' : title,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          focusColor: foil.withValues(alpha: .18),
          hoverColor: foil.withValues(alpha: .07),
          child: ExcludeSemantics(
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: selected ? 1 : 0),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 440),
              curve: Curves.easeInOutCubic,
              builder: (context, turn, _) {
                final front = turn >= .5;
                final angle = (front ? turn - 1 : turn) * math.pi;
                return Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, .0012)
                    ..rotateY(angle),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          ColorFiltered(
                            colorFilter: tint,
                            child: Image.asset(
                              'assets/workshop/tarot-back.png',
                              fit: BoxFit.fill,
                            ),
                          ),
                          if (front) ...[
                            CustomPaint(painter: _ClearMedallion(paper)),
                            FractionallySizedBox(
                              widthFactor: .72,
                              heightFactor: .57,
                              child: LayoutBuilder(
                                builder: (context, area) =>
                                    SingleChildScrollView(
                                      primary: false,
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          minHeight: area.maxHeight,
                                        ),
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            for (final label in materials)
                                              Padding(
                                                padding: EdgeInsets.symmetric(
                                                  vertical: box.maxWidth * .025,
                                                ),
                                                child: Text(
                                                  label,
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    fontFamily: 'Ma Shan Zheng',
                                                    fontFamilyFallback: const [
                                                      'LXGW ZhenKai GB',
                                                    ],
                                                    color: foil,
                                                    fontSize:
                                                        box.maxWidth * .093,
                                                    height: 1.15,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                              ),
                            ),
                          ] else
                            Center(
                              child: SizedBox(
                                width: box.maxWidth * .43,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontFamily: 'Ma Shan Zheng',
                                      fontFamilyFallback: const [
                                        'LXGW ZhenKai GB',
                                      ],
                                      fontSize: box.maxWidth * .118,
                                      letterSpacing: 1.2,
                                      color: foil,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

// The supplied artwork has a solid black field. Clear the seal and its rays
// along the negative space between the medallion and the four corner flourishes.
class _ClearMedallion extends CustomPainter {
  const _ClearMedallion(this.paper);
  final Color paper;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 771, size.height / 1276);
    final opening = Path()
      ..moveTo(174, 178)
      ..lineTo(294, 172)
      ..lineTo(478, 172)
      ..lineTo(597, 178)
      ..lineTo(602, 406)
      ..lineTo(698, 455)
      ..lineTo(698, 821)
      ..lineTo(605, 865)
      ..lineTo(596, 1058)
      ..lineTo(175, 1058)
      ..lineTo(161, 865)
      ..lineTo(72, 821)
      ..lineTo(72, 455)
      ..lineTo(166, 406)
      ..close();
    canvas.drawPath(opening, Paint()..color = paper);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ClearMedallion oldDelegate) => paper != oldDelegate.paper;
}
