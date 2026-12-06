import 'package:flutter/material.dart';

const viberSystemFontFamily = '.AppleSystemUIFont';
const viberFontFallback = <String>['PingFang SC', 'Hiragino Sans GB'];

/// Shared outcome-to-colour mapping across Sessions (ledger, inspector,
/// full request, Overview, conversation directory, and session list).
enum RequestOutcomeTone { changed, blocked, failed, inProgress, succeeded }

@immutable
final class ViberColors extends ThemeExtension<ViberColors> {
  const ViberColors({
    required this.canvas,
    required this.rail,
    required this.panel,
    required this.panelRaised,
    required this.selection,
    required this.selectionStrong,
    required this.divider,
    required this.dividerSoft,
    required this.text,
    required this.textMuted,
    required this.textFaint,
    required this.route,
    required this.verified,
    required this.warning,
    required this.danger,
    required this.focus,
    required this.input,
  });

  // The chrome (canvas and rail) is one tinted frame; work sits on white
  // panels. Selection is neutral; the single accent is the mark's teal.
  static const light = ViberColors(
    canvas: Color(0xFFF3F6F8),
    rail: Color(0xFFF3F6F8),
    panel: Color(0xFFFFFFFF),
    panelRaised: Color(0xFFF6F8F9),
    selection: Color(0xFFE7ECEF),
    selectionStrong: Color(0xFF1B6C80),
    divider: Color(0xFFC6CDD3),
    dividerSoft: Color(0xFFE3E7EA),
    text: Color(0xFF131416),
    textMuted: Color(0xFF55595D),
    textFaint: Color(0xFF666B70),
    route: Color(0xFF1B6C80),
    verified: Color(0xFF1E7B4F),
    warning: Color(0xFF92400E),
    danger: Color(0xFFC4242A),
    focus: Color(0xFF1B6C80),
    input: Color(0xFFFFFFFF),
  );

  static const dark = ViberColors(
    canvas: Color(0xFF08090B),
    rail: Color(0xFF08090B),
    panel: Color(0xFF0F1113),
    panelRaised: Color(0xFF15181B),
    selection: Color(0xFF1D2125),
    selectionStrong: Color(0xFF23788C),
    divider: Color(0xFF333941),
    dividerSoft: Color(0xFF1E2227),
    text: Color(0xFFECEEF0),
    textMuted: Color(0xFFA7ADB4),
    textFaint: Color(0xFF8B9198),
    route: Color(0xFF58B8CD),
    verified: Color(0xFF6FD49A),
    warning: Color(0xFFE2B25A),
    danger: Color(0xFFEF7A74),
    focus: Color(0xFF8FD3E2),
    input: Color(0xFF0B0C0E),
  );

  final Color canvas;
  final Color rail;
  final Color panel;
  final Color panelRaised;
  final Color selection;
  final Color selectionStrong;
  final Color divider;
  final Color dividerSoft;
  final Color text;
  final Color textMuted;
  final Color textFaint;
  final Color route;
  final Color verified;
  final Color warning;
  final Color danger;
  final Color focus;
  final Color input;

  /// One consistent semantic colour for every request outcome across Sessions.
  /// Succeeded uses normal text in rows and verified green only in chart bars.
  Color outcomeColor(RequestOutcomeTone tone, {bool forChart = false}) =>
      switch (tone) {
        RequestOutcomeTone.changed => route,
        RequestOutcomeTone.blocked => danger,
        RequestOutcomeTone.failed => warning,
        RequestOutcomeTone.inProgress => textMuted,
        RequestOutcomeTone.succeeded => forChart ? verified : text,
      };

  @override
  ViberColors copyWith({
    Color? canvas,
    Color? rail,
    Color? panel,
    Color? panelRaised,
    Color? selection,
    Color? selectionStrong,
    Color? divider,
    Color? dividerSoft,
    Color? text,
    Color? textMuted,
    Color? textFaint,
    Color? route,
    Color? verified,
    Color? warning,
    Color? danger,
    Color? focus,
    Color? input,
  }) => ViberColors(
    canvas: canvas ?? this.canvas,
    rail: rail ?? this.rail,
    panel: panel ?? this.panel,
    panelRaised: panelRaised ?? this.panelRaised,
    selection: selection ?? this.selection,
    selectionStrong: selectionStrong ?? this.selectionStrong,
    divider: divider ?? this.divider,
    dividerSoft: dividerSoft ?? this.dividerSoft,
    text: text ?? this.text,
    textMuted: textMuted ?? this.textMuted,
    textFaint: textFaint ?? this.textFaint,
    route: route ?? this.route,
    verified: verified ?? this.verified,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
    focus: focus ?? this.focus,
    input: input ?? this.input,
  );

  @override
  ViberColors lerp(covariant ViberColors? other, double t) {
    if (other == null) return this;
    return ViberColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      rail: Color.lerp(rail, other.rail, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      panelRaised: Color.lerp(panelRaised, other.panelRaised, t)!,
      selection: Color.lerp(selection, other.selection, t)!,
      selectionStrong: Color.lerp(selectionStrong, other.selectionStrong, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      dividerSoft: Color.lerp(dividerSoft, other.dividerSoft, t)!,
      text: Color.lerp(text, other.text, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textFaint: Color.lerp(textFaint, other.textFaint, t)!,
      route: Color.lerp(route, other.route, t)!,
      verified: Color.lerp(verified, other.verified, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      focus: Color.lerp(focus, other.focus, t)!,
      input: Color.lerp(input, other.input, t)!,
    );
  }
}

extension ViberThemeContext on BuildContext {
  ViberColors get viberColors {
    final palette = Theme.of(this).extension<ViberColors>();
    assert(palette != null, 'ViberColors is missing from ThemeData');
    return palette!;
  }
}

/// Geometry shared by the desktop workbench.
///
/// Structural regions (rails, tables, split panes) deliberately stay square.
/// Only interactive controls and bounded content surfaces receive a radius.
abstract final class ViberMetrics {
  static const double controlHeight = 30;
  static const double compactControlHeight = 26;
  static const double optionRowHeight = 32;
  static const double compactSegmentWidth = 58;
  static const double searchHeight = 28;
  static const double compactRowHeight = 26;
  static const double toolbarHeight = 42;
  static const double statusPillHeight = 20;
  static const double compactProgressSize = 16;
  static const double masterPaneWidth = 268;
  static const double masterPaneMinWidth = 220;
  static const double masterPaneMaxWidth = 360;
  static const double sidePanelWidth = 360;
  static const double splitDividerWidth = 5;

  // Dialogs use three intentional widths. Content may still contract to the
  // viewport through AlertDialog constraints; these values are the desktop
  // targets shared by every workbench editor.
  static const double dialogCompactWidth = 420;
  static const double dialogStandardWidth = 520;
  static const double dialogWideWidth = 640;
  static const double dialogMaxHeightRatio = 0.74;

  static const BorderRadius controlRadius = BorderRadius.all(
    Radius.circular(4),
  );
  static const BorderRadius surfaceRadius = BorderRadius.all(
    Radius.circular(8),
  );
  static const BorderRadius dialogRadius = BorderRadius.all(
    Radius.circular(10),
  );
  static const BorderRadius pillRadius = BorderRadius.all(Radius.circular(999));
}

/// A deliberately small type scale for a dense desktop evidence workbench.
abstract final class ViberType {
  static const double page = 22;
  static const double dialog = 18;
  static const double primary = 14;
  static const double title = 13;
  static const double body = 13;
  static const double supporting = 12;
  static const double control = 13;
  // InputDecorator renders floating labels at 75% of this source size.
  static const double floatingFieldLabel = 44 / 3;
  static const double utility = 11;
  static const double micro = 10;
}

/// Layout follows a 4-point rhythm. The 2px token is reserved for strokes,
/// optical alignment, and micro gaps inside an already bounded control.
abstract final class ViberSpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 6;
  static const double md = 8;
  static const double lg = 12;
  static const double xl = 16;
  static const double xxl = 24;
}

/// Shared desktop dialog chrome. Keeping labels and controls on a common
/// content baseline prevents otherwise-identical editors from drifting by a
/// few pixels as they evolve independently.
abstract final class ViberDialogInsets {
  static const EdgeInsets inset = EdgeInsets.symmetric(
    horizontal: ViberSpacing.xl,
    vertical: 20,
  );
  static const EdgeInsets title = EdgeInsets.fromLTRB(
    ViberSpacing.xl,
    14,
    ViberSpacing.xl,
    ViberSpacing.md,
  );
  static const EdgeInsets content = EdgeInsets.fromLTRB(
    ViberSpacing.xl,
    0,
    ViberSpacing.xl,
    ViberSpacing.md,
  );
  static const EdgeInsets actions = EdgeInsets.fromLTRB(
    ViberSpacing.lg,
    ViberSpacing.xs,
    ViberSpacing.lg,
    ViberSpacing.lg,
  );
}

abstract final class ViberTheme {
  static ThemeData light({bool keyboardFocus = true}) => _build(
    brightness: Brightness.light,
    colors: ViberColors.light,
    keyboardFocus: keyboardFocus,
  );

  static ThemeData dark({bool keyboardFocus = true}) => _build(
    brightness: Brightness.dark,
    colors: ViberColors.dark,
    keyboardFocus: keyboardFocus,
  );

  static ThemeData _build({
    required Brightness brightness,
    required ViberColors colors,
    required bool keyboardFocus,
  }) {
    final dark = brightness == Brightness.dark;
    final onAccent = dark ? const Color(0xFF07131D) : Colors.white;
    final scheme =
        (dark
                ? ColorScheme.dark(
                    primary: colors.route,
                    onPrimary: onAccent,
                    secondary: colors.verified,
                    onSecondary: onAccent,
                    error: colors.danger,
                    onError: const Color(0xFF250509),
                    surface: colors.panel,
                    onSurface: colors.text,
                    surfaceContainerHighest: colors.panelRaised,
                    outline: colors.divider,
                    outlineVariant: colors.dividerSoft,
                  )
                : ColorScheme.light(
                    primary: colors.route,
                    onPrimary: onAccent,
                    secondary: colors.verified,
                    onSecondary: Colors.white,
                    error: colors.danger,
                    onError: Colors.white,
                    surface: colors.panel,
                    onSurface: colors.text,
                    surfaceContainerHighest: colors.panelRaised,
                    outline: colors.divider,
                    outlineVariant: colors.dividerSoft,
                  ))
            .copyWith(surfaceTint: Colors.transparent);
    final base = ThemeData(
      brightness: brightness,
      colorScheme: scheme,
      canvasColor: colors.panel,
      scaffoldBackgroundColor: colors.canvas,
      fontFamily: viberSystemFontFamily,
      // Keep desktop controls horizontally economical without silently
      // shrinking the 30px control-height token along the vertical axis.
      visualDensity: const VisualDensity(horizontal: -1, vertical: 0),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      splashFactory: InkSparkle.splashFactory,
      dividerColor: colors.divider,
      focusColor: colors.focus.withValues(alpha: dark ? 0.2 : 0.14),
      hoverColor: (dark ? Colors.white : colors.text).withValues(alpha: 0.055),
      extensions: [colors],
    );
    return base.copyWith(
      iconTheme: IconThemeData(color: colors.textMuted, size: 18),
      textTheme: base.textTheme.copyWith(
        headlineLarge: TextStyle(
          color: colors.text,
          fontFamily: viberSystemFontFamily,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.page,
          height: 1.08,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
        headlineSmall: TextStyle(
          color: colors.text,
          fontFamily: viberSystemFontFamily,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.dialog,
          height: 1.1,
          fontWeight: FontWeight.w600,
        ),
        titleLarge: TextStyle(
          color: colors.text,
          fontFamily: viberSystemFontFamily,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.dialog,
          height: 1.15,
          fontWeight: FontWeight.w600,
        ),
        titleMedium: TextStyle(
          color: colors.text,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.primary,
          height: 1.25,
          fontWeight: FontWeight.w600,
        ),
        titleSmall: TextStyle(
          color: colors.text,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.title,
          height: 1.25,
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: TextStyle(
          color: colors.text,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.body,
          height: 1.38,
        ),
        bodyLarge: TextStyle(
          color: colors.text,
          fontFamilyFallback: viberFontFallback,
          // Material fields inherit bodyLarge. Keep typed values on the same
          // compact scale as select triggers and menu rows.
          fontSize: ViberType.control,
          height: 1,
        ),
        bodySmall: TextStyle(
          color: colors.textMuted,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.supporting,
          height: 1.35,
        ),
        labelLarge: TextStyle(
          color: colors.text,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.control,
          height: 1.2,
          fontWeight: FontWeight.w500,
        ),
        labelMedium: TextStyle(
          color: colors.textMuted,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.utility,
          height: 1.2,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.35,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.panel,
        surfaceTintColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: dark ? 0.56 : 0.32),
        elevation: dark ? 18 : 12,
        insetPadding: ViberDialogInsets.inset,
        actionsPadding: ViberDialogInsets.actions,
        shape: RoundedRectangleBorder(
          borderRadius: ViberMetrics.dialogRadius,
          side: BorderSide(color: colors.divider),
        ),
        titleTextStyle: TextStyle(
          color: colors.text,
          fontFamily: viberSystemFontFamily,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.dialog,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: TextStyle(
          color: colors.text,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.body,
          height: 1.38,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF303A44) : const Color(0xFF25313C),
          borderRadius: ViberMetrics.controlRadius,
          border: Border.all(
            color: dark ? colors.divider : const Color(0xFF25313C),
          ),
        ),
        textStyle: const TextStyle(
          color: Colors.white,
          fontFamily: viberSystemFontFamily,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.supporting,
        ),
        waitDuration: const Duration(milliseconds: 450),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: colors.input,
        hintStyle: TextStyle(
          color: colors.textFaint,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.control,
          height: 1,
        ),
        labelStyle: TextStyle(
          color: colors.textMuted,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.supporting,
          height: 1,
        ),
        floatingLabelStyle: TextStyle(
          color: colors.textMuted,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.floatingFieldLabel,
          height: 1,
          fontWeight: FontWeight.w500,
        ),
        helperStyle: TextStyle(
          color: colors.textMuted,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.utility,
          height: 1.2,
        ),
        counterStyle: TextStyle(
          color: colors.textFaint,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.utility,
          height: 1.2,
        ),
        errorStyle: TextStyle(
          color: colors.danger,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.utility,
          height: 1.2,
        ),
        // A validation message that names the fix is often longer than a
        // narrow field; it wraps instead of being cut off.
        errorMaxLines: 3,
        // The input glyph is 11px high. Symmetric 7.5px padding makes the
        // painted outline fill the same 26px surface as selects and segmented
        // controls; a min-height constraint alone leaves a 17px outline with
        // invisible space below it.
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 7,
          vertical: 8.5,
        ),
        suffixStyle: TextStyle(
          color: colors.textMuted,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.control,
          height: 1,
        ),
        constraints: const BoxConstraints(
          minHeight: ViberMetrics.controlHeight,
        ),
        // Material reserves a 48px mobile tap target for prefix/suffix icons
        // unless the decoration constrains the slot. In this desktop console
        // that silently turns an otherwise-standard field into a 48px row.
        prefixIconConstraints: const BoxConstraints.tightFor(
          width: ViberMetrics.controlHeight,
          height: ViberMetrics.controlHeight,
        ),
        suffixIconConstraints: const BoxConstraints.tightFor(
          width: ViberMetrics.controlHeight,
          height: ViberMetrics.controlHeight,
        ),
        border: OutlineInputBorder(
          borderRadius: ViberMetrics.controlRadius,
          borderSide: BorderSide(color: colors.divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: ViberMetrics.controlRadius,
          borderSide: BorderSide(color: colors.divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: ViberMetrics.controlRadius,
          borderSide: BorderSide(color: colors.focus, width: 1.5),
        ),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        textStyle: TextStyle(
          fontFamily: viberSystemFontFamily,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.control,
          color: colors.text,
        ),
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(colors.panel),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          side: WidgetStatePropertyAll(BorderSide(color: colors.divider)),
          shape: const WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: ViberMetrics.surfaceRadius),
          ),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(colors.panel),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(2),
          shadowColor: WidgetStatePropertyAll(
            Colors.black.withValues(alpha: dark ? 0.24 : 0.12),
          ),
          side: WidgetStatePropertyAll(BorderSide(color: colors.divider)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: ViberSpacing.xxs),
          ),
          shape: const WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: ViberMetrics.surfaceRadius),
          ),
        ),
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(
            Size(0, ViberMetrics.compactControlHeight),
          ),
          maximumSize: const WidgetStatePropertyAll(
            Size(double.infinity, ViberMetrics.compactControlHeight),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: ViberSpacing.md),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: viberSystemFontFamily,
              fontFamilyFallback: viberFontFallback,
              fontSize: ViberType.control,
              fontWeight: FontWeight.w400,
            ),
          ),
          foregroundColor: WidgetStatePropertyAll(colors.text),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (keyboardFocus && states.contains(WidgetState.focused)) {
              return colors.focus.withValues(alpha: dark ? 0.14 : 0.07);
            }
            if (states.contains(WidgetState.hovered)) {
              return colors.selection;
            }
            return Colors.transparent;
          }),
          shape: const WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: ViberMetrics.controlRadius),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.panel,
        surfaceTintColor: Colors.transparent,
        textStyle: TextStyle(
          color: colors.text,
          fontFamily: viberSystemFontFamily,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.control,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: ViberMetrics.surfaceRadius,
          side: BorderSide(color: colors.divider),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style:
            IconButton.styleFrom(
              minimumSize: const Size.square(ViberMetrics.compactControlHeight),
              padding: EdgeInsets.zero,
              shape: const RoundedRectangleBorder(
                borderRadius: ViberMetrics.controlRadius,
              ),
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) =>
                    keyboardFocus && states.contains(WidgetState.focused)
                    ? BorderSide(color: colors.focus, width: 1.5)
                    : BorderSide.none,
              ),
              overlayColor: WidgetStateProperty.resolveWith(
                (states) =>
                    keyboardFocus && states.contains(WidgetState.focused)
                    ? colors.focus.withValues(alpha: dark ? 0.24 : 0.14)
                    : null,
              ),
            ),
      ),
      textButtonTheme: TextButtonThemeData(
        style:
            TextButton.styleFrom(
              foregroundColor: colors.text,
              minimumSize: const Size(0, ViberMetrics.controlHeight),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(
                fontFamily: viberSystemFontFamily,
                fontFamilyFallback: viberFontFallback,
                fontSize: ViberType.control,
                fontWeight: FontWeight.w500,
              ),
              shape: const RoundedRectangleBorder(
                borderRadius: ViberMetrics.controlRadius,
              ),
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) =>
                    keyboardFocus && states.contains(WidgetState.focused)
                    ? BorderSide(color: colors.focus, width: 1.5)
                    : BorderSide.none,
              ),
              overlayColor: WidgetStateProperty.resolveWith(
                (states) =>
                    keyboardFocus && states.contains(WidgetState.focused)
                    ? colors.focus.withValues(alpha: dark ? 0.24 : 0.14)
                    : null,
              ),
            ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style:
            OutlinedButton.styleFrom(
              foregroundColor: colors.text,
              side: BorderSide(color: colors.divider),
              minimumSize: const Size(0, ViberMetrics.controlHeight),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(
                fontFamily: viberSystemFontFamily,
                fontFamilyFallback: viberFontFallback,
                fontSize: ViberType.control,
                fontWeight: FontWeight.w500,
              ),
              shape: const RoundedRectangleBorder(
                borderRadius: ViberMetrics.controlRadius,
              ),
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) =>
                    keyboardFocus && states.contains(WidgetState.focused)
                    ? BorderSide(color: colors.focus, width: 1.5)
                    : BorderSide(color: colors.divider),
              ),
              overlayColor: WidgetStateProperty.resolveWith(
                (states) =>
                    keyboardFocus && states.contains(WidgetState.focused)
                    ? colors.focus.withValues(alpha: dark ? 0.24 : 0.14)
                    : null,
              ),
            ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style:
            FilledButton.styleFrom(
              backgroundColor: colors.selectionStrong,
              foregroundColor: Colors.white,
              disabledBackgroundColor: colors.dividerSoft,
              disabledForegroundColor: colors.textFaint,
              minimumSize: const Size(0, ViberMetrics.controlHeight),
              padding: const EdgeInsets.symmetric(horizontal: 9),
              textStyle: const TextStyle(
                fontFamily: viberSystemFontFamily,
                fontFamilyFallback: viberFontFallback,
                fontSize: ViberType.control,
                fontWeight: FontWeight.w600,
              ),
              shape: const RoundedRectangleBorder(
                borderRadius: ViberMetrics.controlRadius,
              ),
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) =>
                    keyboardFocus && states.contains(WidgetState.focused)
                    ? BorderSide(color: colors.focus, width: 1.5)
                    : BorderSide.none,
              ),
              overlayColor: WidgetStateProperty.resolveWith(
                (states) =>
                    keyboardFocus && states.contains(WidgetState.focused)
                    ? colors.focus.withValues(alpha: dark ? 0.28 : 0.18)
                    : null,
              ),
            ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(
            Size(0, ViberMetrics.controlHeight),
          ),
          maximumSize: const WidgetStatePropertyAll(
            Size(double.infinity, ViberMetrics.controlHeight),
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 6),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: viberSystemFontFamily,
              fontFamilyFallback: viberFontFallback,
              fontSize: ViberType.control,
              fontWeight: FontWeight.w500,
            ),
          ),
          shape: const WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: ViberMetrics.controlRadius),
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.route
                : colors.textMuted,
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.selection
                : colors.panel,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: colors.divider)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colors.panel,
        selectedColor: colors.selection,
        color: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.selection
              : colors.panel,
        ),
        showCheckmark: false,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        selectedShadowColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: ViberMetrics.controlRadius,
        ),
        side: WidgetStateBorderSide.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.focused)
                ? colors.focus
                : colors.divider,
            width: states.contains(WidgetState.focused) ? 1.5 : 1,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        labelStyle: TextStyle(
          fontFamily: viberSystemFontFamily,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.control,
          fontWeight: FontWeight.w500,
          color: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.route
                : colors.textMuted,
          ),
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: viberSystemFontFamily,
          fontFamilyFallback: viberFontFallback,
          fontSize: ViberType.control,
          fontWeight: FontWeight.w600,
          color: colors.route,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.route,
        linearTrackColor: colors.dividerSoft,
      ),
    );
  }
}

/// The filled button that deletes or revokes something. It takes the theme's
/// error colour with its own on-colour, so its label stays readable in the
/// graphite theme too, where the danger red is light. The disabled colours and
/// the focus ring are the theme's filled-button ones.
ButtonStyle dangerFilledButtonStyle(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(
    backgroundColor: scheme.error,
    foregroundColor: scheme.onError,
  );
}

/// A delete icon that stays quiet until it is pointed at or focused: muted at
/// rest, danger red on hover, focus and press. At rest it should not be the
/// most saturated mark on the page. Place it last in its action cluster.
ButtonStyle quietDeleteIconButtonStyle(BuildContext context) {
  final colors = context.viberColors;
  return ButtonStyle(
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return null;
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused) ||
          states.contains(WidgetState.pressed)) {
        return colors.danger;
      }
      return colors.textMuted;
    }),
  );
}

const monoStyle = TextStyle(
  fontFamily: 'Menlo',
  fontFamilyFallback: ['LiberationMono', ...viberFontFallback],
  fontSize: ViberType.utility,
  height: 1.35,
);
