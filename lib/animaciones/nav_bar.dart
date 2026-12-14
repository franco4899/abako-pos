// nav_bar.dart
// Barra de navegación del celular con íconos vectoriales a color y animados.
//
// AbakoNavBar(
//   currentIndex: _tab,
//   onTap: (i) => setState(() => _tab = i),
// )
//
// Cada ícono se anima al elegir su pestaña. Las pestañas no elegidas se ven
// con el color apagado.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter/services.dart';

import '../theme/abako_colors.dart';
import 'abako_theme.dart';

typedef AbakoIconBuilder = CustomPainter Function(Animation<double> t);

class AbakoNavItem {
  const AbakoNavItem(this.label, this.painter);
  final String label;
  /// Recibe la animación (0..1) y devuelve el painter del ícono.
  final AbakoIconBuilder painter;
}

final abakoNavItems = <AbakoNavItem>[
  AbakoNavItem('Inicio', (t) => _HomeIcon(t)),
  AbakoNavItem('Vender', (t) => _BagIcon(t)),
  AbakoNavItem('Caja', (t) => _RegisterIcon(t)),
  AbakoNavItem('Inventario', (t) => _BoxIcon(t)),
  AbakoNavItem('Más', (t) => _MoreIcon(t)),
];

class AbakoNavBar extends StatelessWidget {
  const AbakoNavBar({super.key, required this.currentIndex, required this.onTap, this.items});

  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<AbakoNavItem>? items;

  @override
  Widget build(BuildContext context) {
    final list = items ?? abakoNavItems;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AbakoColors.surface,
        border: Border(top: BorderSide(color: AbakoColors.inputBorder)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
          child: Row(
            children: [
              for (var i = 0; i < list.length; i++)
                Expanded(
                  child: _NavTab(
                    item: list[i],
                    selected: i == currentIndex,
                    onTap: () => onTap(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavTab extends StatefulWidget {
  const _NavTab({required this.item, required this.selected, required this.onTap});
  final AbakoNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_NavTab> createState() => _NavTabState();
}

class _NavTabState extends State<_NavTab> with SingleTickerProviderStateMixin {
  // En reposo vale 1: todos los íconos están en su estado final.
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000), value: 1);
  late final CustomPainter _painter = widget.item.painter(_c);

  void _play() {
    if (MediaQuery.of(context).disableAnimations) return;
    _c.forward(from: 0);
  }

  @override
  void didUpdateWidget(_NavTab old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) _play();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    return Semantics(
      selected: sel,
      button: true,
      label: widget.item.label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: () {
          HapticFeedback.selectionClick();
          if (sel) _play(); // tocar la pestaña actual también la anima
          widget.onTap();
        },
        radius: 32,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: 46,
                height: 34,
                decoration: BoxDecoration(
                  color: sel ? AbakoColors.statusOkBg : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: sel ? 1 : .45),
                  duration: const Duration(milliseconds: 250),
                  builder: (context, s, child) =>
                      ColorFiltered(colorFilter: ColorFilter.matrix(_saturation(s)), child: child),
                  child: AnimatedBuilder(
                    animation: _c,
                    builder: (context, child) => Transform.scale(scale: _bounce(_c.value), child: child),
                    child: CustomPaint(size: const Size.square(28), painter: _painter),
                  ),
                ),
              ),
              const SizedBox(height: 3),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: GoogleFonts.plusJakartaSans(fontSize: 11.5,
                  fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                  color: sel ? AbakoColors.statusOkText : AbakoColors.textMuted,
                ),
                child: Text(widget.item.label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static double _bounce(double t) {
    final p = seg(t, 0, .55, Curves.linear);
    if (p >= 1) return 1;
    if (p < .6) return lerp(.75, 1.15, Curves.easeOut.transform(p / .6));
    return lerp(1.15, 1, Curves.easeInOut.transform((p - .6) / .4));
  }

  static List<double> _saturation(double s) {
    const r = .2126, g = .7152, b = .0722;
    final i = 1 - s;
    return [
      r * i + s, g * i, b * i, 0, 0,
      r * i, g * i + s, b * i, 0, 0,
      r * i, g * i, b * i + s, 0, 0,
      0, 0, 0, 1, 0,
    ];
  }
}

// ---------------------------------------------------------------------------
// Íconos. Todos se dibujan en una caja de 32x32 y reciben t (0..1).

abstract class _IconPainter extends CustomPainter {
  _IconPainter(this.t) : super(repaint: t);
  final Animation<double> t;

  static Paint fill(Color c, [double a = 1]) => Paint()..color = c.withValues(alpha: a);
  static Paint stroke(Color c, double w) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void rrect(Canvas c, double x, double y, double w, double h, double r, Color fillColor,
      {Color? strokeColor = AnimColors.ink, double sw = 1.6}) {
    final rr = RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(r));
    c.drawRRect(rr, fill(fillColor));
    if (strokeColor != null) c.drawRRect(rr, stroke(strokeColor, sw));
  }

  void draw(Canvas canvas, double t);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32);
    draw(canvas, t.value);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _HomeIcon extends _IconPainter {
  _HomeIcon(super.t);

  void _smoke(Canvas c, double t, double from, Offset at, double r) {
    final p = seg(t, from, 1, Curves.easeOut);
    if (p <= 0 || p >= 1) return;
    final a = p < .3 ? p / .3 * .9 : .9 * (1 - (p - .3) / .7);
    c.drawCircle(at + Offset(2 * p, -7 * p), r * (.6 + 1.2 * p), _IconPainter.fill(AnimColors.smoke, a));
  }

  @override
  void draw(Canvas c, double t) {
    _smoke(c, t, .1, const Offset(22.5, 5), 1.6);
    _smoke(c, t, .3, const Offset(23.5, 4), 1.3);
    rrect(c, 20.5, 6.5, 3.4, 6, .8, AnimColors.rust, strokeColor: null);
    final body = Path()
      ..moveTo(6.5, 15)
      ..lineTo(16, 6.8)
      ..lineTo(25.5, 15)
      ..lineTo(25.5, 25.5)
      ..quadraticBezierTo(25.5, 28, 23, 28)
      ..lineTo(9, 28)
      ..quadraticBezierTo(6.5, 28, 6.5, 25.5)
      ..close();
    c.drawPath(body, _IconPainter.fill(AnimColors.cream));
    c.drawPath(body, _IconPainter.stroke(AnimColors.ink, 1.6));
    c.drawPath(
      Path()
        ..moveTo(3.8, 16)
        ..lineTo(16, 5)
        ..lineTo(28.2, 16),
      _IconPainter.stroke(AnimColors.terracotta, 3.4),
    );
    rrect(c, 13, 19, 6, 9, 1.6, AnimColors.greenMid, sw: 1.4);
    c.drawCircle(const Offset(17.3, 23.8), .8, _IconPainter.fill(AnimColors.greenSoft));
  }
}

class _BagIcon extends _IconPainter {
  _BagIcon(super.t);
  static final _dollar = TextPainter(
    text: const TextSpan(
      text: r'$',
      style: TextStyle(fontSize: 5.6, fontWeight: FontWeight.w800, color: AnimColors.green, height: 1),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  void draw(Canvas c, double t) {
    // moneda que cae (se dibuja antes para quedar detrás de la bolsa)
    final p = seg(t, .1, .8, Curves.easeIn);
    if (p > 0 && p < 1) {
      c.save();
      c.translate(16, 6 + lerp(-8, 11, p));
      c.rotate(p * 200 * math.pi / 180);
      c.drawCircle(Offset.zero, 3.6, _IconPainter.fill(AnimColors.coral));
      c.drawCircle(Offset.zero, 3.6, _IconPainter.stroke(AnimColors.rust, 1.4));
      c.drawLine(const Offset(0, -1.7), const Offset(0, 1.7), _IconPainter.stroke(AnimColors.rust, 1.3));
      c.restore();
    }
    c.drawPath(
      Path()
        ..moveTo(11.5, 12.5)
        ..lineTo(11.5, 10.5)
        ..arcToPoint(const Offset(20.5, 10.5), radius: const Radius.circular(4.5))
        ..lineTo(20.5, 12.5),
      _IconPainter.stroke(AnimColors.green, 2.2),
    );
    final body = Path()
      ..moveTo(6.5, 12.5)
      ..lineTo(25.5, 12.5)
      ..lineTo(24, 26.5)
      ..quadraticBezierTo(23.8, 28.6, 21.6, 28.6)
      ..lineTo(10.4, 28.6)
      ..quadraticBezierTo(8.2, 28.6, 8, 26.5)
      ..close();
    c.drawPath(body, _IconPainter.fill(AnimColors.greenMid));
    c.drawPath(body, _IconPainter.stroke(AnimColors.ink, 1.6));
    c.drawLine(const Offset(9.5, 16.5), const Offset(22.5, 16.5), _IconPainter.stroke(AnimColors.mint, 1.6));
    c.drawCircle(const Offset(16, 22.5), 3.4, _IconPainter.fill(AnimColors.cream));
    _dollar.paint(c, Offset(16 - _dollar.width / 2, 22.5 - _dollar.height / 2));
  }
}

class _RegisterIcon extends _IconPainter {
  _RegisterIcon(super.t);

  @override
  void draw(Canvas c, double t) {
    // billete que asoma
    final b = seg(t, .15, .95, Curves.linear);
    if (b > 0 && b < 1) {
      final op = b < .35 ? b / .35 : (b < .75 ? 1.0 : 1 - (b - .75) / .25);
      final dy = b < .75 ? lerp(5, -4, Curves.easeOut.transform(b / .75)) : lerp(-4, -6, (b - .75) / .25);
      c.saveLayer(null, Paint()..color = Colors.black.withValues(alpha: op));
      rrect(c, 11, 3.5 + dy, 10, 6, 1, AnimColors.leaf, strokeColor: AnimColors.leafDark, sw: 1.2);
      c.restore();
    }
    rrect(c, 9, 6.5, 14, 7, 1.8, AnimColors.green, sw: 1.4);
    c.drawLine(const Offset(12, 10), const Offset(17, 10), _IconPainter.stroke(AnimColors.mint, 1.6));
    rrect(c, 5, 13, 22, 11.5, 2.6, AnimColors.sky);
    for (final y in const [17.5, 21.0]) {
      for (final x in const [10.5, 14.5, 18.5]) {
        c.drawCircle(Offset(x, y), 1.3, _IconPainter.fill(AnimColors.cream));
      }
    }
    rrect(c, 21, 16.2, 3, 5, 1, AnimColors.terracotta, strokeColor: null);
    // cajón que se abre
    final d = seg(t, .15, .75, Curves.linear);
    final dy = d > 0 && d < 1 ? math.sin(d * math.pi) * 3 : 0.0;
    rrect(c, 6.5, 24.5 + dy, 19, 4, 1.4, AnimColors.blue, sw: 1.4);
    c.drawLine(Offset(14, 26.5 + dy), Offset(18, 26.5 + dy), _IconPainter.stroke(AnimColors.skyPale, 1.4));
  }
}

class _BoxIcon extends _IconPainter {
  _BoxIcon(super.t);

  @override
  void draw(Canvas c, double t) {
    final p = seg(t, .1, .9, Curves.linear);
    // productos que asoman
    if (p > 0 && p < 1) {
      final op = p < .4 ? p / .4 : (p < .7 ? 1.0 : 1 - (p - .7) / .3);
      final dy = lerp(4, -3, op);
      c.saveLayer(null, Paint()..color = Colors.black.withValues(alpha: op));
      rrect(c, 12, 7 + dy, 4, 8, 1.5, AnimColors.violet, strokeColor: AnimColors.indigo, sw: 1.2);
      c.drawCircle(Offset(19.5, 11 + dy), 2.6, _IconPainter.fill(AnimColors.greenMid));
      c.drawCircle(Offset(19.5, 11 + dy), 2.6, _IconPainter.stroke(AnimColors.ink, 1.2));
      c.restore();
    }
    rrect(c, 5.5, 13.5, 21, 14, 2.4, AnimColors.coral);
    c.drawRect(const Rect.fromLTWH(14, 14.3, 4, 6.2), _IconPainter.fill(AnimColors.coralPale));
    c.drawLine(const Offset(9, 23.5), const Offset(13, 23.5), _IconPainter.stroke(AnimColors.rust, 1.4));
    // tapa que se levanta (gira sobre su esquina inferior izquierda)
    const open = -28 * math.pi / 180;
    double a = 0;
    if (p > 0 && p < 1) {
      if (p < .4) {
        a = open * Curves.easeOutBack.transform(p / .4);
      } else if (p < .65) {
        a = open;
      } else {
        a = open * (1 - Curves.easeOut.transform((p - .65) / .35));
      }
    }
    c.save();
    c.translate(4, 14.1);
    c.rotate(a);
    c.translate(-4, -14.1);
    rrect(c, 4, 9.5, 24, 4.6, 1.6, AnimColors.terracotta);
    c.restore();
  }
}

class _MoreIcon extends _IconPainter {
  _MoreIcon(super.t);

  @override
  void draw(Canvas c, double t) {
    rrect(c, 5, 5, 22, 22, 7.5, AnimColors.lilac);
    const xs = [10.8, 16.0, 21.2];
    for (var i = 0; i < 3; i++) {
      final p = seg(t, .05 + i * .1, .55 + i * .1, Curves.linear);
      final dy = p > 0 && p < 1 ? -4 * math.sin(p * math.pi) : 0.0;
      c.drawCircle(Offset(xs[i], 16 + dy), 2.2, _IconPainter.fill(AnimColors.indigo));
    }
  }
}
