import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Single HUD row that lets non-colliding corner pills size intrinsically
/// before constraining the wider side when the row runs out of width.
final class ViewfinderHudRow extends MultiChildRenderObjectWidget {
  /// Creates a HUD row placing optional [left] and [right] pills with [gap].
  ViewfinderHudRow({super.key, this.left, this.right, this.gap = 8})
    : super(children: <Widget>[?left, ?right]);

  /// Optional pill anchored to the left edge.
  final Widget? left;

  /// Optional pill anchored to the right edge.
  final Widget? right;

  /// Minimum horizontal spacing between [left] and [right] when both exist.
  final double gap;

  bool get _alignSingleRight => left == null && right != null;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderViewfinderHudRow(gap, _alignSingleRight);
  }

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderViewfinderHudRow)
      ..gap = gap
      ..alignSingleRight = _alignSingleRight;
  }
}

final class _HudRowParentData extends ContainerBoxParentData<RenderBox> {}

final class _RenderViewfinderHudRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HudRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HudRowParentData> {
  _RenderViewfinderHudRow(this._gap, this._alignSingleRight);

  double _gap;
  bool _alignSingleRight;

  double get gap => _gap;
  set gap(double value) {
    if (_gap == value) return;
    _gap = value;
    markNeedsLayout();
  }

  bool get alignSingleRight => _alignSingleRight;
  set alignSingleRight(bool value) {
    if (_alignSingleRight == value) return;
    _alignSingleRight = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HudRowParentData) {
      child.parentData = _HudRowParentData();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) => _intrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) => _intrinsicWidth(height);

  double _intrinsicWidth(double height) {
    final first = firstChild;
    if (first == null) return 0;
    final second = childAfter(first);
    final w1 = first.getMaxIntrinsicWidth(height);
    if (second == null) return w1;
    return w1 + _gap + second.getMaxIntrinsicWidth(height);
  }

  @override
  double computeMinIntrinsicHeight(double width) => _intrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _intrinsicHeight(width);

  double _intrinsicHeight(double width) {
    final first = firstChild;
    if (first == null) return 0;
    final second = childAfter(first);
    final h1 = first.getMaxIntrinsicHeight(width);
    if (second == null) return h1;
    return math.max(h1, second.getMaxIntrinsicHeight(width));
  }

  @override
  void performLayout() {
    final maxW = constraints.maxWidth;
    final maxH = constraints.maxHeight;
    final first = firstChild;
    if (first == null) {
      size = constraints.constrain(Size(maxW.isFinite ? maxW : 0, 0));
      return;
    }

    final second = childAfter(first);
    if (second == null) {
      first.layout(
        BoxConstraints(maxWidth: maxW, maxHeight: maxH),
        parentUsesSize: true,
      );
      final rowW = maxW.isFinite ? maxW : first.size.width;
      final dx = _alignSingleRight
          ? math.max(0.0, rowW - first.size.width)
          : 0.0;
      (first.parentData! as _HudRowParentData).offset = Offset(dx, 0);
      size = constraints.constrain(Size(rowW, first.size.height));
      return;
    }

    if (!maxW.isFinite) {
      first.layout(BoxConstraints(maxHeight: maxH), parentUsesSize: true);
      second.layout(BoxConstraints(maxHeight: maxH), parentUsesSize: true);
      final rowH = math.max(first.size.height, second.size.height);
      _positionPair(
        first,
        second,
        first.size.width + _gap + second.size.width,
        rowH,
      );
      return;
    }

    final avail = math.max(0.0, maxW - _gap);
    final leftPref = first.getMaxIntrinsicWidth(maxH);
    final rightPref = second.getMaxIntrinsicWidth(maxH);
    final half = avail / 2;

    if (leftPref + rightPref <= avail) {
      first.layout(
        BoxConstraints(
          maxWidth: math.max(0.0, avail - rightPref),
          maxHeight: maxH,
        ),
        parentUsesSize: true,
      );
      second.layout(
        BoxConstraints(
          maxWidth: math.max(0.0, avail - first.size.width),
          maxHeight: maxH,
        ),
        parentUsesSize: true,
      );
    } else if (leftPref <= half) {
      first.layout(
        BoxConstraints(maxWidth: half, maxHeight: maxH),
        parentUsesSize: true,
      );
      second.layout(
        BoxConstraints(
          maxWidth: math.max(0.0, avail - first.size.width),
          maxHeight: maxH,
        ),
        parentUsesSize: true,
      );
    } else if (rightPref <= half) {
      second.layout(
        BoxConstraints(maxWidth: half, maxHeight: maxH),
        parentUsesSize: true,
      );
      first.layout(
        BoxConstraints(
          maxWidth: math.max(0.0, avail - second.size.width),
          maxHeight: maxH,
        ),
        parentUsesSize: true,
      );
    } else {
      first.layout(
        BoxConstraints(maxWidth: half, maxHeight: maxH),
        parentUsesSize: true,
      );
      second.layout(
        BoxConstraints(maxWidth: half, maxHeight: maxH),
        parentUsesSize: true,
      );
    }

    final rowH = math.max(first.size.height, second.size.height);
    _positionPair(first, second, maxW, rowH);
  }

  void _positionPair(
    RenderBox first,
    RenderBox second,
    double rowW,
    double rowH,
  ) {
    (first.parentData! as _HudRowParentData).offset = Offset(
      0,
      (rowH - first.size.height) / 2,
    );
    (second.parentData! as _HudRowParentData).offset = Offset(
      math.max(first.size.width + _gap, rowW - second.size.width),
      (rowH - second.size.height) / 2,
    );
    size = constraints.constrain(Size(rowW, rowH));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }
}
