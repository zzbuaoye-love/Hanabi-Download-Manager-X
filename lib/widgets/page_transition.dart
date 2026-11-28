import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;

/// 支持的页面切换动效风格（WinUI 3 官方 + Google 官方 animations 包）
enum AppPageTransitionStyle {
  drillIn('drill_in'),
  entrance('entrance'),
  sharedAxisScaled('shared_axis_scaled'),
  sharedAxisHorizontal('shared_axis_horizontal'),
  fadeThrough('fade_through'),
  none('none');

  const AppPageTransitionStyle(this.storageValue);
  final String storageValue;

  bool get usesGoogleAnimations =>
      this == sharedAxisScaled ||
      this == sharedAxisHorizontal ||
      this == fadeThrough;

  static AppPageTransitionStyle fromStorageValue(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in values) {
      if (value.storageValue == normalized) {
        return value;
      }
    }
    return AppPageTransitionStyle.drillIn;
  }
}

/// 统一页面切换动效引擎：
/// - `fluent_ui` 官方：`DrillInPageTransition` / `EntrancePageTransition`
/// - Google 官方 `animations`：`SharedAxisTransition` (scaled / horizontal) / `FadeThroughTransition`
/// - 所有过渡均配置 `fillColor: Colors.transparent` 以适配 Windows Mica/Acrylic 半透明窗口。
class WinUiEntranceMotion {
  const WinUiEntranceMotion._();

  static const Duration duration = Duration(milliseconds: 240);
  static const Duration reverseDuration = Duration(milliseconds: 120);
  static const Curve curve = Cubic(0.22, 1.0, 0.36, 1.0);

  static final Animatable<double> _winUiExitOpacity = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).chain(CurveTween(curve: const Interval(0.0, 0.5, curve: Curves.easeOut)));

  static final Animatable<double> _winUiEnterCurve = CurveTween(curve: curve);

  static Widget build(
    Animation<double> animation,
    Widget child, {
    Animation<double>? secondaryAnimation,
    AppPageTransitionStyle style = AppPageTransitionStyle.drillIn,
  }) {
    final secondary = secondaryAnimation ?? kAlwaysDismissedAnimation;
    switch (style) {
      case AppPageTransitionStyle.drillIn:
        return fluent.DrillInPageTransition(
          animation: animation,
          child: child,
        );
      case AppPageTransitionStyle.entrance:
        return fluent.EntrancePageTransition(
          animation: animation,
          startFrom: 0.05,
          child: child,
        );
      case AppPageTransitionStyle.sharedAxisScaled:
        return SharedAxisTransition(
          animation: animation,
          secondaryAnimation: secondary,
          transitionType: SharedAxisTransitionType.scaled,
          fillColor: Colors.transparent,
          child: child,
        );
      case AppPageTransitionStyle.sharedAxisHorizontal:
        return SharedAxisTransition(
          animation: animation,
          secondaryAnimation: secondary,
          transitionType: SharedAxisTransitionType.horizontal,
          fillColor: Colors.transparent,
          child: child,
        );
      case AppPageTransitionStyle.fadeThrough:
        return FadeThroughTransition(
          animation: animation,
          secondaryAnimation: secondary,
          fillColor: Colors.transparent,
          child: child,
        );
      case AppPageTransitionStyle.none:
        return child;
    }
  }

  /// 为多标签切换场景构建统一双页过渡容器。
  ///
  /// 始终复用同一个 [PageTransitionSwitcher]，且每个进出场子页独立包裹
  /// [RepaintBoundary]，使过渡期间直接合成缓存纹理而非逐帧重绘双页内容。
  static Widget buildSwitcher({
    required Widget child,
    required AppPageTransitionStyle style,
    Duration duration = WinUiEntranceMotion.duration,
    bool reverse = false,
  }) {
    return _StablePageTransitionSwitcher(
      style: style,
      duration: duration,
      reverse: reverse,
      child: child,
    );
  }
}

class _StablePageTransitionSwitcher extends StatefulWidget {
  final Widget child;
  final AppPageTransitionStyle style;
  final Duration duration;
  final bool reverse;

  const _StablePageTransitionSwitcher({
    required this.child,
    required this.style,
    required this.duration,
    required this.reverse,
  });

  @override
  State<_StablePageTransitionSwitcher> createState() =>
      _StablePageTransitionSwitcherState();
}

class _StablePageTransitionSwitcherState
    extends State<_StablePageTransitionSwitcher> {
  final Map<Key?, AppPageTransitionStyle> _entryStyles = {};

  @override
  void initState() {
    super.initState();
    _entryStyles[widget.child.key] = widget.style;
  }

  @override
  void didUpdateWidget(_StablePageTransitionSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child.key != widget.child.key) {
      _entryStyles[widget.child.key] = widget.style;
      if (_entryStyles.length > 16) {
        final keepKeys = {oldWidget.child.key, widget.child.key};
        _entryStyles.removeWhere((k, _) => !keepKeys.contains(k));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentStyle = _entryStyles[widget.child.key] ?? widget.style;
    return PageTransitionSwitcher(
      duration: currentStyle == AppPageTransitionStyle.none
          ? Duration.zero
          : widget.duration,
      reverse: widget.reverse,
      layoutBuilder: (entries) {
        return Stack(
          fit: StackFit.expand,
          alignment: AlignmentDirectional.topStart,
          children: entries,
        );
      },
      transitionBuilder: (entryChild, primaryAnimation, secondaryAnimation) {
        final isolatedChild = RepaintBoundary(child: entryChild);
        final style = _entryStyles[entryChild.key] ?? currentStyle;
        if (style == AppPageTransitionStyle.none) {
          return isolatedChild;
        }
        if (style.usesGoogleAnimations) {
          return WinUiEntranceMotion.build(
            primaryAnimation,
            isolatedChild,
            secondaryAnimation: secondaryAnimation,
            style: style,
          );
        }
        // 使用无状态 Animatable 链替代在 build 中创建未释放的 CurvedAnimation
        final exitOpacity =
            WinUiEntranceMotion._winUiExitOpacity.animate(secondaryAnimation);
        final curvedIn =
            WinUiEntranceMotion._winUiEnterCurve.animate(primaryAnimation);
        return FadeTransition(
          opacity: exitOpacity,
          child: WinUiEntranceMotion.build(
            curvedIn,
            isolatedChild,
            style: style,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// 纯 GPU 合成层驱动的页面切换动画组件：
/// - 恒定树形：`FadeTransition → _PixelTranslateTransition → ScaleTransition → RepaintBoundary`
/// - 动画全过程在 RenderObject/Layer 层直接更新矩阵与 alpha（零 Dart build 重建、静止态 alpha=255 零附加图层）
/// - 支持在全部 6 种风格间任意切换而不触发 IndexedStack reparent。
class PageTransition extends StatefulWidget {
  final Widget child;
  final String pageKey;
  final Duration duration;
  final Curve curve;
  final AppPageTransitionStyle style;

  const PageTransition({
    super.key,
    required this.child,
    required this.pageKey,
    this.duration = WinUiEntranceMotion.duration,
    this.curve = WinUiEntranceMotion.curve,
    this.style = AppPageTransitionStyle.drillIn,
  });

  @override
  State<PageTransition> createState() => _PageTransitionState();
}

class _PageTransitionState extends State<PageTransition>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late AppPageTransitionStyle _activeStyle;
  late Animation<double> _opacityAnimation;
  late Animation<double> _scaleAnimation;
  late Animation<Offset> _pixelOffsetAnimation;

  @override
  void initState() {
    super.initState();
    _activeStyle = widget.style;
    _controller = AnimationController(
      duration: widget.duration,
      vsync: this,
    );
    _rebindAnimations();
    if (_activeStyle == AppPageTransitionStyle.none) {
      _controller.value = 1.0;
    } else {
      _controller.forward();
    }
  }

  void _rebindAnimations() {
    _opacityAnimation = _PageOpacityAnimatable(
      style: _activeStyle,
      curve: widget.curve,
    ).animate(_controller);
    _scaleAnimation = _PageScaleAnimatable(
      style: _activeStyle,
      curve: widget.curve,
    ).animate(_controller);
    _pixelOffsetAnimation = _PageOffsetAnimatable(
      style: _activeStyle,
      curve: widget.curve,
    ).animate(_controller);
  }

  int _transitionToken = 0;

  @override
  void didUpdateWidget(PageTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
    if (oldWidget.pageKey != widget.pageKey) {
      _activeStyle = widget.style;
      _rebindAnimations();
      final token = ++_transitionToken;
      if (_activeStyle == AppPageTransitionStyle.none) {
        _controller.value = 1.0;
      } else {
        // 先定格在起始帧，等新页面首帧布局与纹理生成完毕后再启动计时器，
        // 彻底避免首帧构建耗时吞掉动画前段导致“跳帧感”。
        _controller.stop();
        _controller.value = 0.0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || token != _transitionToken) return;
          if (_activeStyle != AppPageTransitionStyle.none) {
            _controller.forward(from: 0.0);
          }
        });
      }
    } else if (oldWidget.curve != widget.curve) {
      _rebindAnimations();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: FadeTransition(
        opacity: _opacityAnimation,
        child: _PixelTranslateTransition(
          offset: _pixelOffsetAnimation,
          child: ScaleTransition(
            scale: _scaleAnimation,
            alignment: Alignment.center,
            child: RepaintBoundary(
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class _PageOpacityAnimatable extends Animatable<double> {
  const _PageOpacityAnimatable({required this.style, required this.curve});
  final AppPageTransitionStyle style;
  final Curve curve;

  @override
  double transform(double raw) {
    final v = raw.clamp(0.0, 1.0);
    if (v >= 0.999 || style == AppPageTransitionStyle.none) return 1.0;
    return switch (style) {
      AppPageTransitionStyle.drillIn => curve.transform(v),
      AppPageTransitionStyle.entrance =>
        const Interval(0.0, 0.6, curve: Curves.easeOut).transform(v),
      AppPageTransitionStyle.sharedAxisScaled =>
        const Interval(0.15, 0.85, curve: Curves.easeOut).transform(v),
      AppPageTransitionStyle.sharedAxisHorizontal =>
        const Interval(0.1, 0.8, curve: Curves.easeOut).transform(v),
      AppPageTransitionStyle.fadeThrough =>
        const Interval(0.15, 0.9, curve: Curves.easeOut).transform(v),
      AppPageTransitionStyle.none => 1.0,
    };
  }
}

class _PageScaleAnimatable extends Animatable<double> {
  const _PageScaleAnimatable({required this.style, required this.curve});
  final AppPageTransitionStyle style;
  final Curve curve;

  @override
  double transform(double raw) {
    final v = raw.clamp(0.0, 1.0);
    if (v >= 0.999 || style == AppPageTransitionStyle.none) return 1.0;
    return switch (style) {
      AppPageTransitionStyle.drillIn => 0.94 + 0.06 * curve.transform(v),
      AppPageTransitionStyle.sharedAxisScaled =>
        0.92 + 0.08 * Curves.easeOutCubic.transform(v),
      AppPageTransitionStyle.fadeThrough =>
        0.95 + 0.05 * Curves.easeOutCubic.transform(v),
      AppPageTransitionStyle.entrance ||
      AppPageTransitionStyle.sharedAxisHorizontal ||
      AppPageTransitionStyle.none =>
        1.0,
    };
  }
}

class _PageOffsetAnimatable extends Animatable<Offset> {
  const _PageOffsetAnimatable({required this.style, required this.curve});
  final AppPageTransitionStyle style;
  final Curve curve;

  @override
  Offset transform(double raw) {
    final v = raw.clamp(0.0, 1.0);
    if (v >= 0.999 || style == AppPageTransitionStyle.none) return Offset.zero;
    return switch (style) {
      AppPageTransitionStyle.entrance =>
        Offset(0, 20.0 * (1.0 - curve.transform(v))),
      AppPageTransitionStyle.sharedAxisHorizontal =>
        Offset(24.0 * (1.0 - Curves.easeOutCubic.transform(v)), 0),
      AppPageTransitionStyle.drillIn ||
      AppPageTransitionStyle.sharedAxisScaled ||
      AppPageTransitionStyle.fadeThrough ||
      AppPageTransitionStyle.none =>
        Offset.zero,
    };
  }
}

/// 直接操作 TransformLayer 的像素级平移动画组件（避免 SlideTransition 按子项尺寸比例乘算，也避免每帧 rebuild）
class _PixelTranslateTransition extends AnimatedWidget {
  const _PixelTranslateTransition({
    required Animation<Offset> offset,
    required this.child,
  }) : super(listenable: offset);

  final Widget child;

  Animation<Offset> get _offset => listenable as Animation<Offset>;

  @override
  Widget build(BuildContext context) {
    final value = _offset.value;
    return Transform.translate(
      offset: value,
      child: child,
    );
  }
}

/// 保持子页面恒定槽位与状态的双页并行 GPU 过渡栈（替代外包单层 PageTransition 的 IndexedStack）：
/// - 彻底解决旧版 `IndexedStack` 切页瞬间旧页 0ms 硬切消失、画面闪空再弹出的“断帧感”；
/// - 旧页直接复用已缓存的 [RepaintBoundary] GPU 纹理在 110ms 内平滑淡出，新页按选定风格在 240ms 内丝滑入场；
/// - 每个槽位的祖先节点类型始终恒定，绝不触发 Element reparent 或丢失滚动位置。
class AnimatedIndexedStack extends StatefulWidget {
  const AnimatedIndexedStack({
    super.key,
    required this.index,
    required this.children,
    this.duration = WinUiEntranceMotion.duration,
    this.curve = WinUiEntranceMotion.curve,
    this.style = AppPageTransitionStyle.drillIn,
  });

  final int index;
  final List<Widget> children;
  final Duration duration;
  final Curve curve;
  final AppPageTransitionStyle style;

  @override
  State<AnimatedIndexedStack> createState() => _AnimatedIndexedStackState();
}

class _AnimatedIndexedStackState extends State<AnimatedIndexedStack>
    with SingleTickerProviderStateMixin {
  static final Animatable<double> _exitOpacityTween = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).chain(CurveTween(curve: const Interval(0.0, 0.46, curve: Curves.easeOut)));

  late AnimationController _controller;
  late AppPageTransitionStyle _activeStyle;
  late Animation<double> _enterOpacity;
  late Animation<double> _enterScale;
  late Animation<Offset> _enterOffset;
  late Animation<double> _exitOpacity;

  int? _exitingIndex;
  bool _reverseDirection = false;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _activeStyle = widget.style;
    _controller = AnimationController(
      duration: widget.duration,
      vsync: this,
      value: 1.0,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed &&
            _exitingIndex != null &&
            mounted) {
          setState(() => _exitingIndex = null);
        }
      });
    _rebindAnimations();
  }

  void _rebindAnimations() {
    _enterOpacity = _PageOpacityAnimatable(
      style: _activeStyle,
      curve: widget.curve,
    ).animate(_controller);
    _enterScale = _PageScaleAnimatable(
      style: _activeStyle,
      curve: widget.curve,
    ).animate(_controller);
    _enterOffset = _DirectionalPageOffsetAnimatable(
      style: _activeStyle,
      curve: widget.curve,
      reverse: _reverseDirection,
    ).animate(_controller);
    _exitOpacity = _exitOpacityTween.animate(_controller);
  }

  @override
  void didUpdateWidget(AnimatedIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }

    if (oldWidget.index != widget.index) {
      _activeStyle = widget.style;
      _reverseDirection = widget.index < oldWidget.index;
      _rebindAnimations();
      final currentToken = ++_token;

      if (_activeStyle == AppPageTransitionStyle.none ||
          oldWidget.index < 0 ||
          oldWidget.index >= widget.children.length) {
        _exitingIndex = null;
        _controller.value = 1.0;
      } else {
        _exitingIndex = oldWidget.index;
        _controller.stop();
        _controller.value = 0.0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || currentToken != _token) return;
          if (_activeStyle != AppPageTransitionStyle.none) {
            _controller.forward(from: 0.0);
          }
        });
      }
    } else if (oldWidget.curve != widget.curve) {
      _rebindAnimations();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildSlot({
    required int slotIndex,
    required Widget child,
  }) {
    final isActive = slotIndex == widget.index;
    final isExiting =
        slotIndex == _exitingIndex && slotIndex != widget.index;
    final isVisible = isActive || isExiting;

    final opacityAnim = isActive
        ? _enterOpacity
        : (isExiting ? _exitOpacity : kAlwaysCompleteAnimation);
    final scaleAnim = isActive ? _enterScale : kAlwaysCompleteAnimation;
    final offsetAnim = isActive
        ? _enterOffset
        : const AlwaysStoppedAnimation<Offset>(Offset.zero);

    return Offstage(
      key: child.key,
      offstage: !isVisible,
      child: TickerMode(
        enabled: isActive,
        child: IgnorePointer(
          ignoring: !isActive,
          child: FadeTransition(
            opacity: opacityAnim,
            child: _PixelTranslateTransition(
              offset: offsetAnim,
              child: ScaleTransition(
                scale: scaleAnim,
                alignment: Alignment.center,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 各子页槽位已在外部包裹独立 RepaintBoundary，这里无需再套一层外层离屏边界，
    // 避免在 Mica/Acrylic 半透明内容区上多出一层整屏合成层。
    return Stack(
      fit: StackFit.expand,
      alignment: AlignmentDirectional.topStart,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          _buildSlot(slotIndex: i, child: widget.children[i]),
      ],
    );
  }
}

class _DirectionalPageOffsetAnimatable extends Animatable<Offset> {
  const _DirectionalPageOffsetAnimatable({
    required this.style,
    required this.curve,
    required this.reverse,
  });

  final AppPageTransitionStyle style;
  final Curve curve;
  final bool reverse;

  @override
  Offset transform(double raw) {
    final v = raw.clamp(0.0, 1.0);
    if (v >= 0.999 || style == AppPageTransitionStyle.none) return Offset.zero;
    final sign = reverse ? -1.0 : 1.0;
    return switch (style) {
      AppPageTransitionStyle.entrance =>
        Offset(0, 18.0 * sign * (1.0 - curve.transform(v))),
      AppPageTransitionStyle.sharedAxisHorizontal =>
        Offset(24.0 * sign * (1.0 - Curves.easeOutCubic.transform(v)), 0),
      AppPageTransitionStyle.drillIn ||
      AppPageTransitionStyle.sharedAxisScaled ||
      AppPageTransitionStyle.fadeThrough ||
      AppPageTransitionStyle.none =>
        Offset.zero,
    };
  }
}
