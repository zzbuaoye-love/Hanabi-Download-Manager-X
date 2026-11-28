/// 滚动内容边缘的渐隐（可选叠加模糊）。
///
/// 目的：内容滚到页头下沿时不要被硬切出一条直边，而是柔和地消失。
///
/// 关键性能优化：
/// - 标准 `ShaderMask` 即使在未滚动状态（`top == 0 && bottom == 0`）也会无条件推入
///   `ShaderMaskLayer`，强制 GPU 为整页分配全屏离屏纹理（`saveLayer`），导致内部任意
///   按钮悬停、点击缩放及页面过渡动画逐帧承受离屏合成开销。
/// - 本组件采用自定义 [ConditionalShaderMask]（`RenderProxyBox`）：当两端渐隐均为 0 时
///   直接透传 `context.paintChild`（**零离屏图层、零 Shader 分配、且保持恒定树形不丢滚动位置**）；
///   仅在实际发生边缘渐隐时才复用缓存的 `ShaderMaskLayer` 与 `Shader`。
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 上/下边缘的遮罩强度（0 = 不生效，1 = 完整强度）。
typedef _EdgeProgress = ({double top, double bottom});

const _EdgeProgress _idle = (top: 0.0, bottom: 0.0);

/// 仅在 [active] 为 true 时才推入 [ShaderMaskLayer] 的高性能遮罩渲染节点。
///
/// [active] 为 false 时直接绘制子节点，完全避免 `saveLayer` 离屏纹理分配，
/// 同时保持 Widget / Element / RenderObject 树结构恒定。
class ConditionalShaderMask extends SingleChildRenderObjectWidget {
  const ConditionalShaderMask({
    super.key,
    required this.active,
    required this.shaderCallback,
    this.blendMode = BlendMode.dstIn,
    super.child,
  });

  final bool active;
  final ShaderCallback shaderCallback;
  final BlendMode blendMode;

  @override
  RenderConditionalShaderMask createRenderObject(BuildContext context) {
    return RenderConditionalShaderMask(
      active: active,
      shaderCallback: shaderCallback,
      blendMode: blendMode,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderConditionalShaderMask renderObject,
  ) {
    renderObject
      ..active = active
      ..shaderCallback = shaderCallback
      ..blendMode = blendMode;
  }
}

class RenderConditionalShaderMask extends RenderProxyBox {
  RenderConditionalShaderMask({
    required bool active,
    required ShaderCallback shaderCallback,
    required BlendMode blendMode,
  })  : _active = active,
        _shaderCallback = shaderCallback,
        _blendMode = blendMode;

  bool _active;
  bool get active => _active;
  set active(bool value) {
    if (_active == value) return;
    _active = value;
    if (!value) {
      layer = null;
    }
    markNeedsPaint();
    markNeedsCompositingBitsUpdate();
  }

  ShaderCallback _shaderCallback;
  ShaderCallback get shaderCallback => _shaderCallback;
  set shaderCallback(ShaderCallback value) {
    if (identical(_shaderCallback, value)) return;
    _shaderCallback = value;
    if (_active) {
      markNeedsPaint();
    }
  }

  BlendMode _blendMode;
  BlendMode get blendMode => _blendMode;
  set blendMode(BlendMode value) {
    if (_blendMode == value) return;
    _blendMode = value;
    if (_active) {
      markNeedsPaint();
    }
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _active;

  @override
  ShaderMaskLayer? get layer => super.layer as ShaderMaskLayer?;

  @override
  void paint(PaintingContext context, Offset offset) {
    final currentChild = child;
    if (currentChild == null) {
      layer = null;
      return;
    }
    if (!_active || size.isEmpty) {
      layer = null;
      context.paintChild(currentChild, offset);
      return;
    }

    final rect = Offset.zero & size;
    layer ??= ShaderMaskLayer();
    layer!
      ..shader = _shaderCallback(rect)
      ..maskRect = rect
      ..blendMode = _blendMode;
    context.pushLayer(layer!, super.paint, offset);
  }
}

class ScrollEdgeFade extends StatefulWidget {
  const ScrollEdgeFade({
    super.key,
    required this.child,
    this.topExtent = 24,
    this.bottomExtent = 0,
    this.blurSigma = 0,
    this.blurLayers = 3,
  });

  final Widget child;

  /// 顶部渐隐区高度，0 表示不处理顶部。
  final double topExtent;

  /// 底部渐隐区高度，0 表示不处理底部。
  final double bottomExtent;

  /// 边缘处的模糊强度。默认 0（只渐隐不模糊）——
  /// 叠层模糊会在边界留下可见的接缝，多数场景下单纯渐隐更干净。
  final double blurSigma;

  /// 渐进模糊的层数，仅在 [blurSigma] > 0 时有意义。
  final int blurLayers;

  @override
  State<ScrollEdgeFade> createState() => _ScrollEdgeFadeState();
}

class _ScrollEdgeFadeState extends State<ScrollEdgeFade> {
  final ValueNotifier<_EdgeProgress> _progress = ValueNotifier(_idle);

  bool get _hasBlur => widget.blurSigma > 0 && widget.blurLayers > 0;

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical || !metrics.hasContentDimensions) {
      return false;
    }

    double ratio(double distance, double extent) {
      if (extent <= 0) return 0.0;
      final raw = (distance / extent).clamp(0.0, 1.0);
      return (raw * 20).roundToDouble() / 20;
    }

    final next = (
      top: ratio(metrics.pixels - metrics.minScrollExtent, widget.topExtent),
      bottom:
          ratio(metrics.maxScrollExtent - metrics.pixels, widget.bottomExtent),
    );
    if (next != _progress.value) {
      _progress.value = next;
    }
    return false;
  }

  Shader _buildMaskShader(Rect bounds, _EdgeProgress progress) {
    const opaque = Color(0xFF000000);
    const clear = Color(0x00000000);

    final height = bounds.height;
    final top = height <= 0
        ? 0.0
        : ((widget.topExtent * progress.top) / height).clamp(0.0, 0.45);
    final bottom = height <= 0
        ? 0.0
        : ((widget.bottomExtent * progress.bottom) / height).clamp(0.0, 0.45);

    if (top <= 0 && bottom <= 0) {
      return const LinearGradient(colors: [opaque, opaque])
          .createShader(bounds);
    }

    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[
        if (top > 0) clear,
        opaque,
        opaque,
        if (bottom > 0) clear,
      ],
      stops: <double>[
        if (top > 0) 0.0,
        top,
        1 - bottom,
        if (bottom > 0) 1.0,
      ],
    ).createShader(bounds);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.topExtent <= 0 && widget.bottomExtent <= 0) return widget.child;

    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: RepaintBoundary(
        child: ValueListenableBuilder<_EdgeProgress>(
          valueListenable: _progress,
          child: widget.child,
          builder: (context, progress, child) {
            final topActive = widget.topExtent > 0 && progress.top > 0;
            final bottomActive = widget.bottomExtent > 0 && progress.bottom > 0;
            final isMaskActive = topActive || bottomActive;

            final masked = ConditionalShaderMask(
              active: isMaskActive,
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => _buildMaskShader(bounds, progress),
              child: child,
            );

            if (!_hasBlur) return masked;

            return Stack(
              fit: StackFit.passthrough,
              children: [
                masked,
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _EdgeBlur(
                    extent: widget.topExtent * progress.top,
                    sigma: widget.blurSigma,
                    layers: widget.blurLayers,
                    alignment: Alignment.topCenter,
                  ),
                ),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: _EdgeBlur(
                    extent: widget.bottomExtent * progress.bottom,
                    sigma: widget.blurSigma,
                    layers: widget.blurLayers,
                    alignment: Alignment.bottomCenter,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _EdgeBlur extends StatelessWidget {
  const _EdgeBlur({
    required this.extent,
    required this.sigma,
    required this.layers,
    required this.alignment,
  });

  final double extent;
  final double sigma;
  final int layers;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    if (extent <= 0.5) return const SizedBox.shrink();

    final stepSigma = sigma / math.sqrt(layers);

    return IgnorePointer(
      child: SizedBox(
        height: extent,
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < layers; i++)
              Align(
                alignment: alignment,
                child: FractionallySizedBox(
                  alignment: alignment,
                  widthFactor: 1,
                  heightFactor: 1 - i / layers,
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(
                        sigmaX: stepSigma,
                        sigmaY: stepSigma,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
