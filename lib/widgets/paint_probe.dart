import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Invokes [onPaint] each time this subtree is painted (layer ⑥ probe).
class PaintProbe extends SingleChildRenderObjectWidget {
  const PaintProbe({super.key, required this.onPaint, super.child});

  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderPaintProbe(onPaint);

  @override
  void updateRenderObject(BuildContext context, RenderPaintProbe renderObject) {
    renderObject.onPaint = onPaint;
  }
}

class RenderPaintProbe extends RenderProxyBox {
  RenderPaintProbe(this.onPaint);

  VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    onPaint();
    super.paint(context, offset);
  }
}
