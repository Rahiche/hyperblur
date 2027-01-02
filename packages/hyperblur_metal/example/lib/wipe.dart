import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:hyperblur_metal/hyperblur_metal.dart';

const ink = Color(0xff0e1016), panel = Color(0xff191c25);
const mint = Color(0xff71edd0), muted = Color(0xffa7afc1);
const purple = Color(0xffb6a4ff), stroke = Color(0xff2b303e);
const names = ['HyperBlur', 'MPS', 'Core Image', 'Flutter widget'];

class _Photo extends CustomPainter {
  const _Photo(this.source, this.offset);
  final ui.Image source;
  final Offset offset;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / source.width, y = size.height / source.height;
    final matrix = Matrix4.diagonal3Values(x, y, 1)
      ..setTranslationRaw(-offset.dx * x, -offset.dy * y, 0);
    final shader = ui.ImageShader(
      source,
      TileMode.clamp,
      TileMode.clamp,
      matrix.storage,
      filterQuality: FilterQuality.low,
    );
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
    shader.dispose();
  }

  @override
  bool shouldRepaint(_Photo old) =>
      old.offset != offset || old.source != source;
}

class _Right extends CustomClipper<Rect> {
  const _Right(this.x);
  final double x;
  @override
  Rect getClip(Size size) => Rect.fromLTRB(x, 0, size.width, size.height);
  @override
  bool shouldReclip(_Right old) => old.x != x;
}

/// The Flutter example includes live text and a graphic in the captured
/// subtree. Keep its physical capture size equal to the decoded photo.
class Wipe extends StatelessWidget {
  const Wipe({
    super.key,
    required this.image,
    required this.controller,
    required this.method,
    required this.strength,
    required this.offset,
    required this.split,
    required this.onChanged,
    required this.scene,
  });
  final ui.Image image;
  final HyperBlurMetalController controller;
  final int method;
  final double strength, split;
  final Offset offset;
  final ValueChanged<double> onChanged;
  final String scene;

  Widget _source(BuildContext context, bool blurred) {
    final photo = CustomPaint(painter: _Photo(image, offset));
    if (method != 3) return blurred ? controller.view() : photo;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final w = image.width / dpr;
    final child = Stack(
      fit: StackFit.expand,
      children: [
        photo,
        Center(
          child: Text(
            scene,
            style: TextStyle(
              fontSize: w * .126,
              height: 1,
              fontWeight: FontWeight.w800,
              letterSpacing: -w * .005,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
    return FittedBox(
      fit: BoxFit.fill,
      child: SizedBox(
        width: w,
        height: image.height / dpr,
        child: blurred
            ? HyperBlurFilter(sigma: strength / dpr, child: child)
            : child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 16 / 9,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(17),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth, x = split * w;
          void drag(Offset p) => onChanged((p.dx / w).clamp(0, 1));
          Widget tag(String text) => DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(7),
              color: const Color(0xb8090b11),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
              child: Text(
                text,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
          );
          return MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (e) => drag(e.localPosition),
              onHorizontalDragUpdate: (e) => drag(e.localPosition),
              onDoubleTap: () => onChanged(.5),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _source(context, false),
                  ClipRect(clipper: _Right(x), child: _source(context, true)),
                  if (x > 110)
                    Positioned(left: 14, top: 14, child: tag('Original')),
                  if (w - x > 135)
                    Positioned(right: 14, top: 14, child: tag(names[method])),
                  Positioned(
                    left: x - 1,
                    width: 2,
                    top: 0,
                    bottom: 0,
                    child: const ColoredBox(color: Colors.white),
                  ),
                  Positioned(
                    left: x - 17,
                    top: box.maxHeight / 2 - 17,
                    child: const CircleAvatar(
                      radius: 17,
                      backgroundColor: Colors.white,
                      foregroundColor: ink,
                      child: RotatedBox(
                        quarterTurns: 1,
                        child: Icon(Icons.unfold_more_rounded),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}
