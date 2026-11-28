import 'dart:ui' as ui;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_miuix/miuix.dart' as miuix;

/// Shared layout metrics aligned with Miuix / HyperOS 4 dialog and glass rules.
abstract final class MiuixPopupMetrics {
  static const double windowRadius = 22;
  static const double cardRadius = 18;
  static const double controlRadius = 13;
  static const double buttonRadius = 14;
  static const double iconButtonRadius = 11;
  static const double tagRadius = 9;

  static const double horizontalInset = 20;
  static const double verticalInset = 18;
  static const double sectionGap = 12;
  static const double fieldGap = 10;
  static const double contentToActionsGap = 16;
  static const double pairedActionGap = 16;
  static const double compactActionGap = 8;

  static const Duration fastMotion = Duration(milliseconds: 140);
  static const Duration standardMotion = Duration(milliseconds: 220);
  static const Duration stageMotion = Duration(milliseconds: 200);
  static const Duration progressMotion = Duration(milliseconds: 300);
}

/// Returns an authentic HyperOS / Miuix continuous squircle border from
/// `flutter_miuix`.
miuix.MiuixSquircleBorder miuixSquircleBorder(
  double radius, {
  BorderSide side = BorderSide.none,
}) {
  return miuix.MiuixSquircleBorder(
    cornerRadius: radius,
    side: side,
  );
}

/// Preloads HyperOS 4 glass fragment shaders (`MiuixGlassRendering`) once.
Future<void> preloadMiuixGlassShaders() => miuix.MiuixGlassRendering.load();

/// Provides the active [miuix.MiuixBackdrop] to descendant glass cards/surfaces.
class MiuixPopupGlassScope extends InheritedWidget {
  const MiuixPopupGlassScope({
    super.key,
    required this.backdrop,
    required super.child,
  });

  final miuix.MiuixBackdrop? backdrop;

  static miuix.MiuixBackdrop? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<MiuixPopupGlassScope>()
        ?.backdrop;
  }

  @override
  bool updateShouldNotify(MiuixPopupGlassScope oldWidget) =>
      !identical(backdrop, oldWidget.backdrop);
}

/// Semantic color tokens adapted from Miuix v0.9.5-beta03 (`Colors.kt`,
/// commit `3526cfe2ca0779c5a2eab99af8737a96c9a8a885`) for Flutter popups.
///
/// Product-specific `warning` and `success` roles are explicitly defined here
/// because Miuix `Colors` provides `error` only and no built-in warning/success
/// token family.
class MiuixPopupColors {
  const MiuixPopupColors({
    required this.isDark,
    required this.surface,
    required this.background,
    required this.surfaceContainer,
    required this.surfaceContainerHigh,
    required this.surfaceContainerHighest,
    required this.secondaryContainer,
    required this.onSecondaryContainer,
    required this.secondaryVariant,
    required this.secondaryVariantHover,
    required this.secondaryVariantPressed,
    required this.onSecondaryVariant,
    required this.disabledSecondaryVariant,
    required this.disabledOnSecondaryVariant,
    required this.primary,
    required this.primaryHover,
    required this.primaryPressed,
    required this.onPrimary,
    required this.disabledPrimaryButton,
    required this.disabledOnPrimaryButton,
    required this.tertiaryContainer,
    required this.onTertiaryContainer,
    required this.error,
    required this.onError,
    required this.errorContainer,
    required this.onErrorContainer,
    required this.warning,
    required this.warningContainer,
    required this.success,
    required this.successContainer,
    required this.onSurface,
    required this.onSurfaceSecondary,
    required this.onSurfaceVariantSummary,
    required this.onSurfaceVariantActions,
    required this.disabledOnSurface,
    required this.dividerLine,
    required this.outline,
  });

  final bool isDark;
  final Color surface;
  final Color background;
  final Color surfaceContainer;
  final Color surfaceContainerHigh;
  final Color surfaceContainerHighest;
  final Color secondaryContainer;
  final Color onSecondaryContainer;
  final Color secondaryVariant;
  final Color secondaryVariantHover;
  final Color secondaryVariantPressed;
  final Color onSecondaryVariant;
  final Color disabledSecondaryVariant;
  final Color disabledOnSecondaryVariant;
  final Color primary;
  final Color primaryHover;
  final Color primaryPressed;
  final Color onPrimary;
  final Color disabledPrimaryButton;
  final Color disabledOnPrimaryButton;
  final Color tertiaryContainer;
  final Color onTertiaryContainer;
  final Color error;
  final Color onError;
  final Color errorContainer;
  final Color onErrorContainer;
  final Color warning;
  final Color warningContainer;
  final Color success;
  final Color successContainer;
  final Color onSurface;
  final Color onSurfaceSecondary;
  final Color onSurfaceVariantSummary;
  final Color onSurfaceVariantActions;
  final Color disabledOnSurface;
  final Color dividerLine;
  final Color outline;

  /// Pinned Miuix `lightColorScheme()` tokens (`0.9.5-beta03`).
  static const MiuixPopupColors light = MiuixPopupColors(
    isDark: false,
    surface: Color(0xFFF7F7F7),
    background: Color(0xFFFFFFFF),
    surfaceContainer: Color(0xFFFFFFFF),
    surfaceContainerHigh: Color(0xFFE8E8E8),
    surfaceContainerHighest: Color(0xFFE8E8E8),
    secondaryContainer: Color(0xFFF0F0F0),
    onSecondaryContainer: Color(0xFFA9A9A9),
    secondaryVariant: Color(0xFFF0F0F0),
    secondaryVariantHover: Color(0xFFE5E5E5),
    secondaryVariantPressed: Color(0xFFDADADA),
    onSecondaryVariant: Color(0xFF303030),
    disabledSecondaryVariant: Color(0xFFF2F2F2),
    disabledOnSecondaryVariant: Color(0xFFB2B2B2),
    primary: Color(0xFF3482FF),
    primaryHover: Color(0xFF2876F5),
    primaryPressed: Color(0xFF1F69E0),
    onPrimary: Color(0xFFFFFFFF),
    disabledPrimaryButton: Color(0xFFC2D9FF),
    disabledOnPrimaryButton: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFEAF2FF),
    onTertiaryContainer: Color(0xFF3482FF),
    error: Color(0xFFE94634),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFDF6F4),
    onErrorContainer: Color(0xFF410002),
    warning: Color(0xFFB45309),
    warningContainer: Color(0x1FD97706),
    success: Color(0xFF0A8754),
    successContainer: Color(0xFFE8F7F0),
    onSurface: Color(0xFF000000),
    onSurfaceSecondary: Color(0xCC000000),
    onSurfaceVariantSummary: Color(0x99000000),
    onSurfaceVariantActions: Color(0x66000000),
    disabledOnSurface: Color(0xFFB2B2B2),
    dividerLine: Color(0xFFE0E0E0),
    outline: Color(0xFFD9D9D9),
  );

  /// Pinned Miuix `darkColorScheme()` tokens (`0.9.5-beta03`).
  static const MiuixPopupColors dark = MiuixPopupColors(
    isDark: true,
    surface: Color(0xFF000000),
    background: Color(0xFF242424),
    surfaceContainer: Color(0xFF242424),
    surfaceContainerHigh: Color(0xFF242424),
    surfaceContainerHighest: Color(0xFF2D2D2D),
    secondaryContainer: Color(0xFF363636),
    onSecondaryContainer: Color(0xFF7C7C7C),
    secondaryVariant: Color(0xFF434343),
    secondaryVariantHover: Color(0xFF505050),
    secondaryVariantPressed: Color(0xFF3A3A3A),
    onSecondaryVariant: Color(0xFFD9D9D9),
    disabledSecondaryVariant: Color(0xFF404040),
    disabledOnSecondaryVariant: Color(0xFF707170),
    primary: Color(0xFF277AF7),
    primaryHover: Color(0xFF3586FF),
    primaryPressed: Color(0xFF1F6BE0),
    onPrimary: Color(0xFFFFFFFF),
    disabledPrimaryButton: Color(0xFF253E64),
    disabledOnPrimaryButton: Color(0xFF677893),
    tertiaryContainer: Color(0xFF2B3B54),
    onTertiaryContainer: Color(0xFF4788FF),
    error: Color(0xFFF12522),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFF2E0603),
    onErrorContainer: Color(0xFFFFDAD6),
    warning: Color(0xFFF59E0B),
    warningContainer: Color(0x26F59E0B),
    success: Color(0xFF34D399),
    successContainer: Color(0x2134D399),
    onSurface: Color(0xFFF2F2F2),
    onSurfaceSecondary: Color(0xCCFFFFFF),
    onSurfaceVariantSummary: Color(0x80FFFFFF),
    onSurfaceVariantActions: Color(0x66FFFFFF),
    disabledOnSurface: Color(0xFF666666),
    dividerLine: Color(0xFF393939),
    outline: Color(0xFF404040),
  );

  static MiuixPopupColors of(BuildContext context) {
    final miuixTheme = miuix.MiuixTheme.maybeOf(context);
    final brightness =
        miuixTheme?.brightness ?? FluentTheme.of(context).brightness;
    return brightness == Brightness.dark ? dark : light;
  }

  /// Grouped card surface fill with readable opacity over translucent DWM host.
  Color cardFill({required bool translucent}) => translucent
      ? surfaceContainer.withValues(alpha: isDark ? 0.78 : 0.86)
      : surfaceContainer.withValues(alpha: isDark ? 0.90 : 0.96);

  /// Subtle Miuix-style rim stroke for window and card boundaries.
  Color rimStroke({required bool translucent}) {
    if (isDark) {
      return Colors.white.withValues(alpha: translucent ? 0.11 : 0.08);
    }
    return outline.withValues(alpha: translucent ? 0.45 : 0.55);
  }

  /// Subtle inner surface fill for recessed fields and metric tiles inside cards.
  Color innerFieldFill({required bool hovered, bool focused = false}) {
    if (focused) {
      return isDark
          ? surfaceContainerHighest.withValues(alpha: 0.92)
          : background.withValues(alpha: 0.96);
    }
    if (hovered) {
      return isDark
          ? secondaryVariant.withValues(alpha: 0.68)
          : surfaceContainerHigh.withValues(alpha: 0.68);
    }
    return isDark
        ? secondaryContainer.withValues(alpha: 0.58)
        : secondaryContainer.withValues(alpha: 0.68);
  }
}

/// Bridges the current [FluentTheme] brightness and font stack into an official
/// `flutter_miuix` [miuix.MiuixTheme] so all Miuix glass and motion widgets
/// resolve native Miuix tokens and main-app typography automatically.
class MiuixPopupThemeBridge extends StatelessWidget {
  const MiuixPopupThemeBridge({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fluent = FluentTheme.of(context);
    final bodyStyle = fluent.typography.body;
    final family = bodyStyle?.fontFamily;
    final fallbacks = bodyStyle?.fontFamilyFallback;
    final baseStyles = miuix.defaultTextStyles();
    TextStyle applyFont(TextStyle s) =>
        (family != null && family.isNotEmpty) ||
                (fallbacks != null && fallbacks.isNotEmpty)
            ? s.copyWith(fontFamily: family, fontFamilyFallback: fallbacks)
            : s;
    final textStyles = miuix.MiuixTextStyles(
      main: applyFont(baseStyles.main),
      paragraph: applyFont(baseStyles.paragraph),
      body1: applyFont(baseStyles.body1),
      body2: applyFont(baseStyles.body2),
      button: applyFont(baseStyles.button),
      footnote1: applyFont(baseStyles.footnote1),
      footnote2: applyFont(baseStyles.footnote2),
      headline1: applyFont(baseStyles.headline1),
      headline2: applyFont(baseStyles.headline2),
      subtitle: applyFont(baseStyles.subtitle),
      title1: applyFont(baseStyles.title1),
      title2: applyFont(baseStyles.title2),
      title3: applyFont(baseStyles.title3),
      title4: applyFont(baseStyles.title4),
    );
    return miuix.MiuixTheme(
      data: fluent.brightness == Brightness.dark
          ? miuix.MiuixThemeData.dark(textStyles: textStyles)
          : miuix.MiuixThemeData.light(textStyles: textStyles),
      child: child,
    );
  }
}

/// Hosts a real `flutter_miuix` [miuix.MiuixLayerBackdrop] canvas behind popup
/// content and applies the official OS4 [miuix.MiuixHighlight] bloom rim.
class MiuixPopupGlassHost extends StatefulWidget {
  const MiuixPopupGlassHost({
    super.key,
    required this.colors,
    required this.backgroundColor,
    required this.translucent,
    required this.child,
    this.radius = MiuixPopupMetrics.windowRadius,
    this.expand = true,
    this.accentColor,
  });

  final MiuixPopupColors colors;
  final Color backgroundColor;
  final bool translucent;
  final Widget child;
  final double radius;
  final bool expand;
  final Color? accentColor;

  @override
  State<MiuixPopupGlassHost> createState() => _MiuixPopupGlassHostState();
}

class _StaticAmbientBackdrop extends miuix.MiuixBackdrop {
  _StaticAmbientBackdrop(this._hostKey);

  final GlobalKey _hostKey;
  ui.Image? _snapshot;
  double _pixelRatio = 1.0;
  Object? _renderKey;

  @override
  bool get isCoordinatesDependent => true;

  @override
  ui.Image? get snapshot => _snapshot;

  @override
  Offset? get globalOffset {
    final box = _hostKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.attached && box.hasSize) {
      return box.localToGlobal(Offset.zero);
    }
    return null;
  }

  @override
  double get pixelRatio => _pixelRatio;

  @override
  bool get hasContent => _snapshot != null && globalOffset != null;

  void ensureRendered({
    required Size size,
    required double dpr,
    required _FixedAmbientGlowPainter painter,
  }) {
    if (size.isEmpty) return;
    final key = (
      size.width.round(),
      size.height.round(),
      dpr,
      painter.backgroundColor,
      painter.primaryGlow,
      painter.secondaryGlow,
      painter.translucent,
    );
    if (_renderKey == key && _snapshot != null) return;
    _renderKey = key;
    _pixelRatio = dpr;
    final w = (size.width * dpr).ceil().clamp(1, 4096);
    final h = (size.height * dpr).ceil().clamp(1, 4096);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(dpr);
    painter.paint(canvas, size);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(w, h);
    picture.dispose();
    final old = _snapshot;
    _snapshot = image;
    notifyListeners();
    old?.dispose();
  }

  @override
  void dispose() {
    _snapshot?.dispose();
    _snapshot = null;
    super.dispose();
  }
}

class _MiuixPopupGlassHostState extends State<MiuixPopupGlassHost> {
  final GlobalKey _hostKey = GlobalKey();
  late final _StaticAmbientBackdrop _backdrop;

  @override
  void initState() {
    super.initState();
    _backdrop = _StaticAmbientBackdrop(_hostKey);
    miuix.MiuixGlassRendering.load();
  }

  @override
  void dispose() {
    _backdrop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final accent = widget.accentColor ?? c.primary;
    final glowStrength = widget.translucent
        ? (c.isDark ? 0.14 : 0.10)
        : (c.isDark ? 0.18 : 0.12);
    final secondaryGlowStrength = widget.translucent
        ? (c.isDark ? 0.08 : 0.07)
        : (c.isDark ? 0.11 : 0.09);

    final painter = _FixedAmbientGlowPainter(
      backgroundColor: widget.backgroundColor,
      primaryGlow: accent.withValues(alpha: glowStrength),
      secondaryGlow: (c.isDark ? c.onTertiaryContainer : c.primary)
          .withValues(alpha: secondaryGlowStrength),
      translucent: widget.translucent,
    );
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;

    final stack = Stack(
      key: _hostKey,
      fit: widget.expand ? StackFit.expand : StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = constraints.biggest;
                  if (size.isFinite && !size.isEmpty) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      _backdrop.ensureRendered(
                        size: size,
                        dpr: dpr,
                        painter: painter,
                      );
                    });
                  }
                  return CustomPaint(painter: painter);
                },
              ),
            ),
          ),
        ),
        MiuixPopupGlassScope(
          backdrop: _backdrop,
          child: widget.child,
        ),
      ],
    );

    // Native standalone Win32 windows (`expand == true`) already have their
    // outer corner mask owned by Windows DWM (Win11 DWMWCP_ROUND = 8px).
    // Clipping Flutter to a larger 22px/10px squircle leaves black/bare corner
    // slivers between the DWM frame and Flutter's clip, so fill full-bleed.
    if (widget.expand) {
      return stack;
    }

    final outerShape = miuixSquircleBorder(
      widget.radius,
      side: BorderSide(
        color: c.rimStroke(translucent: widget.translucent),
        width: 1,
      ),
    );

    return DecoratedBox(
      decoration: ShapeDecoration(shape: outerShape),
      position: DecorationPosition.foreground,
      child: ClipPath(
        clipper: ShapeBorderClipper(
          shape: miuixSquircleBorder(widget.radius),
        ),
        child: stack,
      ),
    );
  }
}

class _FixedAmbientGlowPainter extends CustomPainter {
  const _FixedAmbientGlowPainter({
    required this.backgroundColor,
    required this.primaryGlow,
    required this.secondaryGlow,
    required this.translucent,
  });

  final Color backgroundColor;
  final Color primaryGlow;
  final Color secondaryGlow;
  final bool translucent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = backgroundColor);

    // Top-left primary glow anchored in fixed logical pixels so expanding
    // lower sections never stretches or shifts lighting behind upper cards.
    final primaryCenter = Offset(size.width * 0.12, 24);
    const primaryRadius = 380.0;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          primaryCenter,
          primaryRadius,
          [primaryGlow, primaryGlow.withValues(alpha: 0.0)],
        ),
    );

    final secondaryCenter = Offset(size.width * 0.92, size.height - 16);
    const secondaryRadius = 260.0;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          secondaryCenter,
          secondaryRadius,
          [secondaryGlow, secondaryGlow.withValues(alpha: 0.0)],
        ),
    );
  }

  @override
  bool shouldRepaint(_FixedAmbientGlowPainter oldDelegate) =>
      backgroundColor != oldDelegate.backgroundColor ||
      primaryGlow != oldDelegate.primaryGlow ||
      secondaryGlow != oldDelegate.secondaryGlow ||
      translucent != oldDelegate.translucent;
}

/// Miuix HyperOS 4 soft-light glass card backed by `flutter_miuix`
/// [miuix.MiuixGlassPanel] (OS4 blur, 3-layer color blend, refraction,
/// directional bloom stroke, and continuous SDF mask).
class MiuixPopupCard extends StatelessWidget {
  const MiuixPopupCard({
    super.key,
    required this.colors,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = MiuixPopupMetrics.cardRadius,
    this.translucent = false,
    this.fillColor,
    this.borderColor,
    this.shading = false,
    this.useGlassBackdrop = true,
  });

  final MiuixPopupColors colors;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool translucent;
  final Color? fillColor;
  final Color? borderColor;
  final bool shading;
  final bool useGlassBackdrop;

  @override
  Widget build(BuildContext context) {
    final backdrop =
        useGlassBackdrop ? MiuixPopupGlassScope.maybeOf(context) : null;
    final shape = miuix.MiuixGlassShape(cornerRadius: radius);
    final stroke = borderColor == Colors.transparent
        ? null
        : miuix.MiuixGlassStrokes.forTheme(colors.isDark);
    final material = miuix.MiuixGlassMaterials.puredThinGlass(colors.isDark);

    Widget content = Padding(padding: padding, child: child);
    if (fillColor != null) {
      content = DecoratedBox(
        decoration: ShapeDecoration(
          color: fillColor,
          shape: miuixSquircleBorder(
            radius,
            side: borderColor != null && borderColor != Colors.transparent
                ? BorderSide(color: borderColor!, width: 1)
                : BorderSide.none,
          ),
        ),
        child: content,
      );
    }

    return miuix.MiuixGlassPanel(
      backdrop: fillColor == null ? backdrop : null,
      material: material,
      shape: shape,
      fill: fillColor ?? colors.cardFill(translucent: translucent),
      stroke: stroke,
      shadow: colors.isDark
          ? miuix.MiuixGlassShadows.floating
          : miuix.MiuixGlassShadows.low,
      shading: shading,
      child: content,
    );
  }
}

/// Miuix `SmallTitle` section header placed outside a grouped [MiuixPopupCard].
class MiuixPopupSmallTitle extends StatelessWidget {
  const MiuixPopupSmallTitle({
    super.key,
    required this.text,
    required this.colors,
    this.padding = const EdgeInsetsDirectional.only(start: 6, bottom: 6),
  });

  final String text;
  final MiuixPopupColors colors;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Text(
        text,
        style: TextStyle(
          color: colors.onSurfaceVariantSummary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          height: 1.25,
        ),
      ),
    );
  }
}

/// Miuix compact tag (`10dp` h / `5dp` v padding, optional icon, `4dp` gap).
class MiuixPopupTag extends StatelessWidget {
  const MiuixPopupTag({
    super.key,
    required this.text,
    required this.backgroundColor,
    required this.foregroundColor,
    this.icon,
    this.dotColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
  });

  final String text;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData? icon;
  final Color? dotColor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: backgroundColor,
        shape: miuixSquircleBorder(MiuixPopupMetrics.tagRadius),
      ),
      child: Padding(
        padding: padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dotColor != null) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
            ] else if (icon != null) ...[
              Icon(icon, size: 13, color: foregroundColor),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FluentTheme.of(context).typography.caption?.copyWith(
                  color: foregroundColor,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.15,
                  height: 1.15,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Miuix-style filled text field with animated focus outline and clean label.
class MiuixPopupTextField extends StatefulWidget {
  const MiuixPopupTextField({
    super.key,
    required this.controller,
    required this.label,
    required this.placeholder,
    required this.colors,
    this.leadingIcon,
    this.trailing,
    this.autofocus = false,
    this.enabled = true,
    this.hasError = false,
    this.maxLines = 1,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String placeholder;
  final MiuixPopupColors colors;
  final IconData? leadingIcon;
  final Widget? trailing;
  final bool autofocus;
  final bool enabled;
  final bool hasError;
  final int maxLines;
  final VoidCallback? onSubmitted;

  @override
  State<MiuixPopupTextField> createState() => _MiuixPopupTextFieldState();
}

class _MiuixPopupTextFieldState extends State<MiuixPopupTextField> {
  late final FocusNode _focusNode;
  bool _isFocused = false;
  bool _isHovered = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  void _handleFocusChange() {
    if (!mounted) return;
    if (_isFocused != _focusNode.hasFocus) {
      setState(() => _isFocused = _focusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_handleFocusChange)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final focusColor = widget.hasError
        ? c.error
        : (c.isDark ? c.onTertiaryContainer : c.primary);
    final fillColor = c.innerFieldFill(
      hovered: _isHovered && !_isFocused,
      focused: _isFocused,
    );
    final borderColor = widget.hasError
        ? c.error
        : (_isFocused
            ? focusColor
            : (c.isDark
                ? Colors.white.withValues(alpha: _isHovered ? 0.10 : 0.05)
                : c.outline.withValues(alpha: _isHovered ? 0.55 : 0.28)));

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: MiuixPopupMetrics.fastMotion,
        curve: Curves.easeOutCubic,
        constraints: const BoxConstraints(minHeight: 50),
        decoration: ShapeDecoration(
          color: fillColor,
          shape: miuixSquircleBorder(
            MiuixPopupMetrics.controlRadius,
            side: BorderSide(
              color: borderColor,
              // Keep border width constant so focus/blur never alters
              // AnimatedContainer's decoration padding or shifts sibling layout.
              width: 1.4,
            ),
          ),
          shadows: (_isFocused || widget.hasError)
              ? [
                  BoxShadow(
                    color: focusColor.withValues(alpha: c.isDark ? 0.22 : 0.14),
                    blurRadius: 10,
                    spreadRadius: 0.5,
                  ),
                ]
              : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            if (widget.leadingIcon != null) ...[
              AnimatedContainer(
                duration: MiuixPopupMetrics.fastMotion,
                curve: Curves.easeOutCubic,
                width: 28,
                height: 28,
                decoration: ShapeDecoration(
                  color: (_isFocused || widget.hasError)
                      ? focusColor.withValues(alpha: c.isDark ? 0.18 : 0.12)
                      : c.surfaceContainer.withValues(
                          alpha: c.isDark ? 0.45 : 0.72,
                        ),
                  shape: miuixSquircleBorder(8),
                ),
                alignment: Alignment.center,
                child: Icon(
                  widget.leadingIcon,
                  size: 15,
                  color: (_isFocused || widget.hasError)
                      ? focusColor
                      : c.onSurfaceVariantSummary,
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ExcludeSemantics(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        color: widget.hasError
                            ? c.error
                            : (_isFocused
                                ? focusColor
                                : c.onSurfaceVariantSummary),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                      ),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Semantics(
                    label: widget.label,
                    child: TextBox(
                      controller: widget.controller,
                      focusNode: _focusNode,
                      autofocus: widget.autofocus,
                      enabled: widget.enabled,
                      maxLines: widget.maxLines,
                      placeholder: widget.placeholder,
                      placeholderStyle: TextStyle(
                        color: c.onSecondaryContainer,
                        fontSize: 13,
                        height: 1.25,
                      ),
                      style: TextStyle(
                        color: widget.enabled
                            ? c.onSurface
                            : c.disabledOnSurface,
                        fontSize: 13,
                        height: 1.25,
                      ),
                      cursorColor: focusColor,
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      decoration: const WidgetStatePropertyAll(
                        BoxDecoration(
                          color: Colors.transparent,
                          border: Border.fromBorderSide(BorderSide.none),
                          borderRadius: BorderRadius.zero,
                        ),
                      ),
                      foregroundDecoration: const WidgetStatePropertyAll(
                        BoxDecoration(
                          border: Border.fromBorderSide(BorderSide.none),
                        ),
                      ),
                      onSubmitted: (_) => widget.onSubmitted?.call(),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.trailing != null) ...[
              const SizedBox(width: 8),
              widget.trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Shared Miuix button style using pinned `ButtonDefaults` color pairs.
ButtonStyle miuixPopupButtonStyle(
  MiuixPopupColors colors, {
  bool primary = false,
  bool iconOnly = false,
  bool subtle = false,
  bool destructive = false,
}) {
  return ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.isDisabled) {
        if (subtle) return Colors.transparent;
        return primary
            ? colors.disabledPrimaryButton
            : colors.disabledSecondaryVariant;
      }
      if (destructive && (states.isHovered || states.isPressed)) {
        return colors.error;
      }
      if (states.isPressed) {
        return primary ? colors.primaryPressed : colors.secondaryVariantPressed;
      }
      if (states.isHovered) {
        return primary ? colors.primaryHover : colors.secondaryVariantHover;
      }
      if (subtle) return Colors.transparent;
      return primary ? colors.primary : colors.secondaryVariant;
    }),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.isDisabled) {
        if (subtle) return colors.onSurfaceVariantActions;
        return primary
            ? colors.disabledOnPrimaryButton
            : colors.disabledOnSecondaryVariant;
      }
      if (destructive && (states.isHovered || states.isPressed)) {
        return colors.onError;
      }
      if (subtle) return colors.onSurfaceSecondary;
      return primary ? colors.onPrimary : colors.onSecondaryVariant;
    }),
    padding: WidgetStatePropertyAll(
      iconOnly
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    ),
    shape: WidgetStatePropertyAll(
      miuixSquircleBorder(
        iconOnly
            ? MiuixPopupMetrics.iconButtonRadius
            : MiuixPopupMetrics.buttonRadius,
      ),
    ),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
  );
}

/// HyperOS 4 / Folme spring-driven entrance wrapper using
/// [miuix.MiuixGlassMotion.dialogEnter].
class MiuixGlassEntrance extends StatefulWidget {
  const MiuixGlassEntrance({
    super.key,
    required this.child,
    this.initialScale = 0.96,
  });

  final Widget child;
  final double initialScale;

  @override
  State<MiuixGlassEntrance> createState() => _MiuixGlassEntranceState();
}

class _MiuixGlassEntranceState extends State<MiuixGlassEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this, value: 0.0);
    _controller.animateWith(
      SpringSimulation(miuix.MiuixGlassMotion.dialogEnter, 0.0, 1.0, 0.0),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        final opacity = t.clamp(0.0, 1.0);
        final scale = widget.initialScale + (1.0 - widget.initialScale) * t;
        return Opacity(
          opacity: opacity,
          child: Transform.scale(scale: scale, child: child),
        );
      },
      child: widget.child,
    );
  }
}

/// HyperOS / Folme tactile spring-scale wrapper using
/// [miuix.MiuixGlassMotion.pressDown] and [miuix.MiuixGlassMotion.pressUp].
class MiuixSpringPress extends StatefulWidget {
  const MiuixSpringPress({
    super.key,
    required this.child,
    this.enabled = true,
    this.pressedScale = 0.965,
  });

  final Widget child;
  final bool enabled;
  final double pressedScale;

  @override
  State<MiuixSpringPress> createState() => _MiuixSpringPressState();
}

class _MiuixSpringPressState extends State<MiuixSpringPress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scaleController;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _scaleController = AnimationController.unbounded(vsync: this, value: 1.0);
  }

  @override
  void dispose() {
    _scaleController.dispose();
    super.dispose();
  }

  void _setPressed(bool value) {
    if (!widget.enabled && value) return;
    if (_pressed == value) return;
    _pressed = value;
    final target = (_pressed && widget.enabled) ? widget.pressedScale : 1.0;
    final spring = _pressed
        ? miuix.MiuixGlassMotion.pressDown
        : miuix.MiuixGlassMotion.pressUp;
    _scaleController.animateWith(
      SpringSimulation(spring, _scaleController.value, target, 0.0),
    );
  }

  @override
  void didUpdateWidget(covariant MiuixSpringPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pressed) {
      _setPressed(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedBuilder(
        animation: _scaleController,
        builder: (context, child) => Transform.scale(
          scale: _scaleController.value,
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Miuix HyperOS 4 glass dialog action button built on `flutter_miuix`
/// [miuix.MiuixPressable] (Folme sink spring) and
/// [miuix.MiuixGlassDialogButtonDefaults].
class MiuixPopupButton extends StatelessWidget {
  const MiuixPopupButton({
    super.key,
    required this.label,
    required this.colors,
    required this.onPressed,
    this.icon,
    this.isPrimary = false,
    this.isLoading = false,
  });

  final String label;
  final MiuixPopupColors colors;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isPrimary;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final role = isPrimary
        ? miuix.MiuixGlassDialogButtonRole.primary
        : miuix.MiuixGlassDialogButtonRole.normal;
    final buttonColors = miuix.MiuixGlassDialogButtonDefaults.buttonColors(
      context,
      role: role,
    );
    final bgColor = enabled ? buttonColors.color : buttonColors.disabledColor;
    final fgColor = enabled
        ? buttonColors.contentColor
        : buttonColors.disabledContentColor;
    final shape = miuixSquircleBorder(MiuixPopupMetrics.buttonRadius);
    final glassShape = miuix.MiuixGlassShape(
      cornerRadius: MiuixPopupMetrics.buttonRadius,
    );

    final buttonBody = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 42),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: IconTheme.merge(
          data: IconThemeData(color: fgColor),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: fgColor),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (isLoading) ...[
                  SizedBox.square(
                    dimension: 15,
                    child: Center(
                      child: miuix.MiuixInfiniteProgressIndicator(
                        color: fgColor,
                        size: 14,
                        strokeWidth: 1.8,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                ] else if (icon != null) ...[
                  SizedBox.square(
                    dimension: 15,
                    child: Center(
                      child: Icon(icon, size: 15, color: fgColor),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: fgColor,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return miuix.MiuixPressable(
      onPressed: onPressed,
      enabled: enabled,
      feedbackType: miuix.MiuixPressFeedbackType.sink,
      sinkAmount: 0.965,
      shape: shape,
      overlayColor: isPrimary ? Colors.white : colors.onSurface,
      child: miuix.MiuixGlassPanel(
        // Matches upstream MiuixGlassDialogButton: translucent tonal fill +
        // OS4 bloom stroke without redundant per-frame backdrop re-blur.
        backdrop: null,
        shape: glassShape,
        fill: bgColor,
        stroke: miuix.MiuixGlassStrokes.small(colors.isDark),
        shadow: null,
        shading: false,
        child: buttonBody,
      ),
    );
  }
}

/// Miuix standalone icon button preserving an accessible desktop hit target.
class MiuixPopupIconButton extends StatelessWidget {
  const MiuixPopupIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.colors,
    required this.onPressed,
    this.dimension = 34,
    this.iconSize = 15,
    this.subtle = true,
    this.isDestructive = false,
    this.onTapDown,
  });

  final String tooltip;
  final IconData icon;
  final MiuixPopupColors colors;
  final VoidCallback? onPressed;
  final double dimension;
  final double iconSize;
  final bool subtle;
  final bool isDestructive;
  final GestureTapDownCallback? onTapDown;

  @override
  Widget build(BuildContext context) {
    return MiuixSpringPress(
      enabled: onPressed != null,
      pressedScale: 0.92,
      child: Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          label: tooltip,
          enabled: onPressed != null,
          child: SizedBox.square(
            dimension: dimension,
            child: Button(
              onPressed: onPressed,
              onTapDown: onPressed == null ? null : onTapDown,
              style: miuixPopupButtonStyle(
                colors,
                iconOnly: true,
                subtle: subtle,
                destructive: isDestructive,
              ),
              child: Icon(icon, size: iconSize),
            ),
          ),
        ),
      ),
    );
  }
}

/// Smoothly reveals or collapses an inline error banner.
class MiuixErrorReveal extends StatelessWidget {
  const MiuixErrorReveal({
    super.key,
    required this.errorText,
    required this.icon,
    required this.colors,
    this.topSpacing = 10,
  });

  final String? errorText;
  final IconData icon;
  final MiuixPopupColors colors;
  final double topSpacing;

  @override
  Widget build(BuildContext context) {
    final text = errorText;
    return AnimatedSize(
      duration: MiuixPopupMetrics.standardMotion,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: MiuixPopupMetrics.fastMotion,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, -0.08),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: text == null
            ? const SizedBox.shrink(key: ValueKey('no-error'))
            : Padding(
                key: ValueKey(text),
                padding: EdgeInsets.only(top: topSpacing),
                child: MiuixPopupErrorBanner(
                  text: text,
                  icon: icon,
                  colors: colors,
                ),
              ),
      ),
    );
  }
}

/// Miuix HyperOS 4 stage transition combining fade, subtle slide, micro-scale,
/// and transient foreground blur while locking outgoing subtrees from pointer,
/// focus, and semantics events.
class MiuixStageSwitcher extends StatelessWidget {
  const MiuixStageSwitcher({
    super.key,
    required this.child,
    this.duration = MiuixPopupMetrics.stageMotion,
    this.slideOffsetY = 0.035,
    this.maxTransitionBlur = 4.0,
  });

  final Widget child;
  final Duration duration;
  final double slideOffsetY;
  final double maxTransitionBlur;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: miuix.MiuixMotion.standardDecelerate,
      switchOutCurve: miuix.MiuixMotion.standardAccelerate,
      transitionBuilder: (child, animation) {
        final isIncoming = child.key == this.child.key;
        final offset = Tween<Offset>(
          begin: Offset(0, isIncoming ? slideOffsetY : -slideOffsetY * 0.6),
          end: Offset.zero,
        ).animate(animation);
        final scale = Tween<double>(
          begin: isIncoming ? 0.982 : 0.99,
          end: 1.0,
        ).animate(animation);
        return AnimatedBuilder(
          animation: animation,
          builder: (context, inner) {
            final blurSigma =
                (1.0 - animation.value).clamp(0.0, 1.0) * maxTransitionBlur;
            final filtered = blurSigma > 0.12
                ? ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(
                      sigmaX: blurSigma,
                      sigmaY: blurSigma,
                      tileMode: TileMode.decal,
                    ),
                    child: inner,
                  )
                : inner!;
            return FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: offset,
                child: ScaleTransition(
                  scale: scale,
                  alignment: Alignment.topCenter,
                  child: filtered,
                ),
              ),
            );
          },
          child: child,
        );
      },
      layoutBuilder: (current, outgoing) => Stack(
        alignment: Alignment.topCenter,
        children: [
          for (final oldChild in outgoing)
            IgnorePointer(
              key: oldChild.key,
              child: ExcludeFocus(
                child: ExcludeSemantics(child: oldChild),
              ),
            ),
          if (current != null) current,
        ],
      ),
      child: child,
    );
  }
}

/// Miuix semantic error feedback banner (`errorContainer` + `onErrorContainer`).
class MiuixPopupErrorBanner extends StatelessWidget {
  const MiuixPopupErrorBanner({
    super.key,
    required this.text,
    required this.icon,
    required this.colors,
  });

  final String text;
  final IconData icon;
  final MiuixPopupColors colors;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.errorContainer,
        shape: miuixSquircleBorder(
          MiuixPopupMetrics.controlRadius,
          side: BorderSide(
            color: colors.error.withValues(alpha: colors.isDark ? 0.35 : 0.22),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1.5),
              child: Icon(icon, size: 14, color: colors.error),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: FluentTheme.of(context).typography.body?.copyWith(
                      color: colors.onErrorContainer,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Miuix rounded-capsule progress bar with smooth value tweening and an
/// optional subtle shimmer sweep while actively transferring.
class MiuixAnimatedProgressBar extends StatefulWidget {
  const MiuixAnimatedProgressBar({
    super.key,
    required this.value,
    required this.colors,
    this.accentColor,
    this.height = 8,
    this.indeterminate = false,
    this.shimmer = false,
  });

  final double value;
  final MiuixPopupColors colors;
  final Color? accentColor;
  final double height;
  final bool indeterminate;
  final bool shimmer;

  @override
  State<MiuixAnimatedProgressBar> createState() =>
      _MiuixAnimatedProgressBarState();
}

class _MiuixAnimatedProgressBarState extends State<MiuixAnimatedProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerController;

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1650),
    );
    _syncShimmer();
  }

  @override
  void didUpdateWidget(covariant MiuixAnimatedProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shimmer != widget.shimmer ||
        oldWidget.indeterminate != widget.indeterminate) {
      _syncShimmer();
    }
  }

  void _syncShimmer() {
    if (widget.shimmer && !widget.indeterminate) {
      if (!_shimmerController.isAnimating) {
        _shimmerController.repeat();
      }
    } else {
      _shimmerController.stop();
    }
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final color = widget.accentColor ?? c.primary;
    final trackColor = c.isDark
        ? c.secondaryContainer.withValues(alpha: 0.9)
        : c.secondaryContainer;

    if (widget.indeterminate) {
      return miuix.MiuixLinearProgressIndicator(
        progress: null,
        height: widget.height,
        colors: miuix.MiuixProgressIndicatorColors(
          foregroundColor: color,
          disabledForegroundColor: c.disabledPrimaryButton,
          backgroundColor: trackColor,
        ),
      );
    }

    final clamped = widget.value.clamp(0.0, 1.0).toDouble();
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        width: double.infinity,
        height: widget.height,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: clamped),
          duration: MiuixPopupMetrics.progressMotion,
          curve: Curves.easeOutCubic,
          builder: (context, animatedValue, _) {
            return Stack(
              children: [
                Positioned.fill(child: ColoredBox(color: trackColor)),
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: animatedValue,
                  heightFactor: 1,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedContainer(
                          duration: MiuixPopupMetrics.fastMotion,
                          color: color,
                        ),
                        if (widget.shimmer && animatedValue > 0.02)
                          AnimatedBuilder(
                            animation: _shimmerController,
                            builder: (context, _) {
                              final t = _shimmerController.value;
                              final beginX = -1.4 + t * 2.8;
                              return DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment(beginX - 0.5, 0),
                                    end: Alignment(beginX + 0.5, 0),
                                    colors: [
                                      Colors.white.withValues(alpha: 0.0),
                                      Colors.white.withValues(alpha: 0.30),
                                      Colors.white.withValues(alpha: 0.0),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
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
