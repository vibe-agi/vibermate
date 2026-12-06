import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/app_copy.dart';
import 'viber_theme.dart';

/// A restrained desktop loading mark for bounded workbench regions.
///
/// Material's unconstrained circular indicator is sized as a primary mobile
/// affordance. Evidence panels only need a quiet progress cue, so they share
/// this smaller geometry instead of each choosing an arbitrary spinner size.
final class CompactProgressIndicator extends StatelessWidget {
  const CompactProgressIndicator({this.semanticsLabel, super.key});

  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: ViberMetrics.compactProgressSize,
      child: CircularProgressIndicator(
        strokeWidth: 1.4,
        semanticsLabel: semanticsLabel,
      ),
    );
  }
}

/// Quiet loading feedback for a bounded desktop pane.
///
/// A row keeps the indicator and label on one baseline, so loading does not
/// read as a primary empty state or pull attention away from neighboring
/// panes that are still usable.
final class CompactLoadingMessage extends StatelessWidget {
  const CompactLoadingMessage({required this.label, super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        container: true,
        liveRegion: true,
        label: label,
        child: ExcludeSemantics(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CompactProgressIndicator(),
              const SizedBox(width: ViberSpacing.sm),
              Flexible(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A narrow desktop split handle. The adjacent pane must also expose an
/// ordinary button for collapsing it, so resizing is never the only path.
final class WorkbenchPaneDivider extends StatelessWidget {
  const WorkbenchPaneDivider({
    required this.onDrag,
    required this.label,
    super.key,
  });

  final ValueChanged<double> onDrag;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (details) => onDrag(details.delta.dx),
          child: SizedBox(
            width: ViberMetrics.splitDividerWidth,
            child: Center(
              child: VerticalDivider(
                width: 1,
                color: context.viberColors.divider,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

@immutable
final class CompactSegment<T> {
  const CompactSegment({
    required this.value,
    required this.label,
    this.icon,
    this.key,
  });

  final T value;
  final String label;
  final IconData? icon;
  final Key? key;
}

/// A desktop-sized segmented selector. Material's segmented button retains
/// touch-first internal minimums even when the surrounding theme is compact.
final class CompactSegmentedControl<T> extends StatelessWidget {
  const CompactSegmentedControl({
    required this.segments,
    required this.selected,
    required this.onSelected,
    this.minSegmentWidth = 58,
    this.expanded = false,
    super.key,
  });

  final List<CompactSegment<T>> segments;
  final T selected;
  final ValueChanged<T>? onSelected;
  final double minSegmentWidth;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.viberColors.panel,
          border: Border.all(color: context.viberColors.divider),
          borderRadius: ViberMetrics.controlRadius,
        ),
        child: ClipRRect(
          borderRadius: ViberMetrics.controlRadius,
          child: SizedBox(
            height: ViberMetrics.controlHeight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var index = 0; index < segments.length; index++)
                  if (expanded)
                    Expanded(
                      child: _CompactSegmentButton<T>(
                        segment: segments[index],
                        selected: segments[index].value == selected,
                        enabled: onSelected != null,
                        minWidth: minSegmentWidth,
                        drawDivider: index > 0,
                        onPressed: onSelected == null
                            ? null
                            : () => onSelected!(segments[index].value),
                      ),
                    )
                  else
                    _CompactSegmentButton<T>(
                      segment: segments[index],
                      selected: segments[index].value == selected,
                      enabled: onSelected != null,
                      minWidth: minSegmentWidth,
                      drawDivider: index > 0,
                      onPressed: onSelected == null
                          ? null
                          : () => onSelected!(segments[index].value),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _CompactSegmentButton<T> extends StatelessWidget {
  const _CompactSegmentButton({
    required this.segment,
    required this.selected,
    required this.enabled,
    required this.minWidth,
    required this.drawDivider,
    required this.onPressed,
  });

  final CompactSegment<T> segment;
  final bool selected;
  final bool enabled;
  final double minWidth;
  final bool drawDivider;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final foreground = selected
        ? context.viberColors.route
        : enabled
        ? context.viberColors.textMuted
        : context.viberColors.textFaint;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: segment.label,
      child: Material(
        color: selected ? context.viberColors.selection : Colors.transparent,
        child: InkWell(
          key: segment.key,
          onTap: onPressed,
          focusColor: context.viberColors.focus.withValues(alpha: 0.13),
          child: Container(
            constraints: BoxConstraints(minWidth: minWidth),
            height: ViberMetrics.controlHeight,
            padding: const EdgeInsets.symmetric(horizontal: ViberSpacing.md),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: drawDivider
                  ? Border(left: BorderSide(color: context.viberColors.divider))
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (segment.icon case final icon?) ...[
                  Icon(icon, size: 12, color: foreground),
                  const SizedBox(width: ViberSpacing.xs),
                ],
                Flexible(
                  child: Text(
                    segment.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: foreground,
                      height: 1,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Search field with an explicit desktop baseline. A fixed height prevents the
/// hint from drifting when prefix/suffix icons have different constraints.
final class CompactSearchField extends StatelessWidget {
  const CompactSearchField({
    required this.hintText,
    required this.onChanged,
    this.controller,
    this.onClear,
    this.clearLabel,
    super.key,
  });

  final String hintText;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;
  final VoidCallback? onClear;
  final String? clearLabel;

  @override
  Widget build(BuildContext context) {
    final canClear = onClear != null && (controller?.text.isNotEmpty ?? false);
    return SizedBox(
      height: ViberMetrics.searchHeight,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        textAlignVertical: TextAlignVertical.center,
        cursorHeight: 13,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: context.viberColors.text,
          height: 1,
        ),
        decoration: InputDecoration(
          hintText: hintText,
          contentPadding: EdgeInsets.zero,
          prefixIcon: const Icon(Icons.search, size: 15),
          prefixIconConstraints: const BoxConstraints.tightFor(
            width: ViberMetrics.searchHeight,
            height: ViberMetrics.searchHeight,
          ),
          suffixIcon: canClear
              ? IconButton(
                  onPressed: onClear,
                  tooltip: clearLabel,
                  icon: const Icon(Icons.close, size: 13),
                )
              : null,
          suffixIconConstraints: const BoxConstraints.tightFor(
            width: ViberMetrics.searchHeight,
            height: ViberMetrics.searchHeight,
          ),
        ),
      ),
    );
  }
}

/// External labels keep dense form fields legible without Material's floating
/// label geometry increasing every row to a mobile-sized control.
final class CompactLabeledControl extends StatelessWidget {
  const CompactLabeledControl({
    required this.label,
    required this.child,
    this.detail,
    this.help,
    this.copy,
    super.key,
  }) : assert(help == null || copy != null);

  final String label;
  final Widget child;
  final String? detail;
  final String? help;

  /// Words the help button and its dialog; needed with [help].
  final AppCopy? copy;

  /// Every label sits on a line of this height, with or without an ⓘ, so
  /// each is the same distance from its field and the compact ⓘ keeps at least
  /// a 24x24 hit target.
  static const double labelLineHeight = 24;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      label,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: context.viberColors.textMuted,
        letterSpacing: 0.1,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: labelLineHeight),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (help case final explanation?) ...[
                Flexible(child: text),
                const SizedBox(width: ViberSpacing.xxs),
                ContextHelpButton(
                  title: label,
                  message: explanation,
                  copy: copy!,
                  compact: true,
                ),
              ] else
                Flexible(child: ExcludeSemantics(child: text)),
            ],
          ),
        ),
        const SizedBox(height: ViberSpacing.xs),
        Semantics(label: label, child: child),
        if (detail case final value?) ...[
          const SizedBox(height: ViberSpacing.xs),
          Text(value, style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    );
  }
}

/// A consistent section boundary for dialog forms.
///
/// Supporting copy sits below the title rather than competing for horizontal
/// space. This keeps translated text readable and prevents section headings
/// from colliding with the first field on narrow windows.
final class CompactFormSectionHeader extends StatelessWidget {
  const CompactFormSectionHeader({
    required this.title,
    this.detail,
    this.trailing,
    this.uppercase = false,
    super.key,
  });

  final String title;
  final String? detail;
  final Widget? trailing;
  final bool uppercase;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                uppercase ? title.toUpperCase() : title,
                style: uppercase
                    ? Theme.of(context).textTheme.labelMedium
                    : Theme.of(context).textTheme.labelLarge,
              ),
            ),
            ?trailing,
          ],
        ),
        if (detail case final value?) ...[
          const SizedBox(height: ViberSpacing.xxs),
          Text(
            value,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.viberColors.textMuted,
            ),
          ),
        ],
      ],
    );
  }
}

/// Responsive field rows shared by desktop dialogs.
///
/// A dialog may use two or three columns when there is room, but every field
/// falls back to one readable column before labels or values are truncated.
final class ResponsiveFormGrid extends StatelessWidget {
  const ResponsiveFormGrid({
    required this.children,
    this.maxColumns = 2,
    super.key,
  });

  final List<Widget> children;
  final int maxColumns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = maxColumns >= 3 && constraints.maxWidth >= 600
            ? 3
            : maxColumns >= 2 && constraints.maxWidth >= 420
            ? 2
            : 1;
        final width =
            (constraints.maxWidth - (columns - 1) * ViberSpacing.md) / columns;
        return Wrap(
          spacing: ViberSpacing.md,
          runSpacing: ViberSpacing.md,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}

/// Shared small switch drawing with a desktop-sized hit target.
final class CompactSwitch extends StatelessWidget {
  const CompactSwitch({
    required this.value,
    required this.onChanged,
    this.switchKey,
    super.key,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Key? switchKey;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 44,
    height: 32,
    child: Transform.scale(
      scale: .60,
      transformHitTests: false,
      child: Switch(
        key: switchKey,
        value: value,
        onChanged: onChanged,
        padding: EdgeInsets.zero,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
  );
}

/// A quiet, wrapping permission row with a full-row pointer target. Only the
/// checkbox's painted mark is reduced; its native focus and keyboard behavior
/// and the disclosure beside it remain available.
final class CompactCheckboxField extends StatelessWidget {
  const CompactCheckboxField({
    required this.value,
    required this.label,
    required this.description,
    required this.onChanged,
    super.key,
  });

  final bool value;
  final String label;
  final String description;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return MergeSemantics(
      child: InkWell(
        canRequestFocus: false,
        borderRadius: ViberMetrics.controlRadius,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: ViberSpacing.xs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: 32,
                child: Transform.scale(
                  scale: 16 / 18,
                  child: Checkbox(
                    value: value,
                    onChanged: onChanged == null
                        ? null
                        : (selected) => onChanged!(selected ?? false),
                    side: WidgetStateBorderSide.resolveWith((states) {
                      if (states.contains(WidgetState.selected)) {
                        return BorderSide.none;
                      }
                      return BorderSide(
                        color: states.contains(WidgetState.disabled)
                            ? colors.divider
                            : colors.textFaint,
                        width: 1.25,
                      );
                    }),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(2),
                    ),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
              const SizedBox(width: ViberSpacing.xs),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: ViberSpacing.xs),
                      Text(
                        description,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A single-line desktop checkbox row for bounded option groups.
///
/// The stock [CheckboxListTile] keeps mobile list-tile geometry even under a
/// compact theme. This row presents the option and its protocol route as one
/// scannable record while retaining a full-row pointer target and native
/// checkbox keyboard semantics.
final class CompactCheckboxOption extends StatelessWidget {
  const CompactCheckboxOption({
    required this.value,
    required this.label,
    required this.detail,
    required this.onChanged,
    this.subtitle,
    super.key,
  });

  final bool value;
  final String label;
  final String detail;
  final String? subtitle;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;
    return MergeSemantics(
      child: InkWell(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: hasSubtitle ? 44 : ViberMetrics.optionRowHeight,
          ),
          child: ColoredBox(
            color: value ? context.viberColors.selection : Colors.transparent,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: ViberSpacing.md,
                vertical: hasSubtitle ? 6 : 0,
              ),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: ViberMetrics.controlHeight,
                    child: Checkbox(
                      value: value,
                      onChanged: onChanged == null
                          ? null
                          : (selected) => onChanged!(selected ?? false),
                      visualDensity: const VisualDensity(
                        horizontal: -4,
                        vertical: -4,
                      ),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                  const SizedBox(width: ViberSpacing.md),
                  Expanded(
                    flex: 5,
                    child: hasSubtitle
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                              Text(
                                subtitle!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: context.viberColors.textMuted,
                                    ),
                              ),
                            ],
                          )
                        : Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                  ),
                  const SizedBox(width: ViberSpacing.md),
                  Flexible(
                    flex: 4,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: monoStyle.copyWith(
                          fontSize: ViberType.utility,
                          color: context.viberColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Desktop select control with menu rows that follow the workbench's compact
/// geometry. Flutter's [DropdownButton] hard-codes 48px popup rows, which is
/// appropriate for touch surfaces but visually coarse in this desktop app.
final class CompactSelectField<T> extends StatefulWidget {
  const CompactSelectField({
    required this.items,
    required this.onChanged,
    this.initialValue,
    this.decoration = const InputDecoration(),
    this.isExpanded = false,
    this.menuItemHeight = ViberMetrics.compactControlHeight,
    this.menuMaxLines = 1,
    this.selectedItemBuilder,
    this.validator,
    this.placeholder,
    super.key,
  });

  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final T? initialValue;
  final InputDecoration decoration;
  final bool isExpanded;
  final double menuItemHeight;
  final int menuMaxLines;
  final Widget Function(BuildContext context, DropdownMenuItem<T> selectedItem)?
  selectedItemBuilder;
  final FormFieldValidator<T>? validator;
  final String? placeholder;

  @override
  State<CompactSelectField<T>> createState() => _CompactSelectFieldState<T>();
}

final class _CompactSelectFieldState<T> extends State<CompactSelectField<T>> {
  T? _value;
  bool _focused = false;

  // Held here, above the FormField that is re-keyed on every choice, so focus
  // stays on the field after one is made.
  final _focusNode = FocusNode(debugLabel: 'CompactSelectField');

  @override
  void initState() {
    super.initState();
    _value = widget.initialValue;
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  /// Back to the field once the menu has gone, unless something else took
  /// focus meanwhile (a click on another field closes the menu too).
  void _returnFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focusNode.canRequestFocus) return;
      final current = FocusManager.instance.primaryFocus;
      if (current == null ||
          current is FocusScopeNode ||
          current == _focusNode) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant CompactSelectField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialValue != widget.initialValue) {
      _value = widget.initialValue;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormField<T>(
      key: ValueKey(_value),
      initialValue: _value,
      validator: widget.validator,
      builder: (field) {
        final enabled =
            widget.onChanged != null &&
            widget.items.any((item) => item.enabled);
        final selected = widget.items
            .where((item) => item.value == field.value)
            .firstOrNull;
        // The menu opens on the current choice, or on the first one there is,
        // so the arrow keys start from there.
        final focusTarget = selected != null && selected.enabled
            ? selected
            : widget.items.where((item) => item.enabled).firstOrNull;
        return LayoutBuilder(
          builder: (context, constraints) {
            final menuWidth = constraints.hasBoundedWidth
                ? constraints.maxWidth
                : null;
            final menuTextStyle =
                Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.viberColors.text,
                  fontWeight: FontWeight.w400,
                ) ??
                const TextStyle();
            final menuFontSize = menuTextStyle.fontSize ?? ViberType.supporting;
            final menuScale =
                (MediaQuery.textScalerOf(context).scale(menuFontSize) /
                        menuFontSize)
                    .clamp(1.0, double.infinity);
            final menuItemHeight = widget.menuItemHeight * menuScale;
            final menuHeight = (widget.items.length * menuItemHeight + 4)
                .clamp(32.0, 240.0)
                .toDouble();
            return MenuAnchor(
              childFocusNode: _focusNode,
              onClose: _returnFocus,
              crossAxisUnconstrained: false,
              alignmentOffset: const Offset(0, ViberSpacing.xs),
              style: MenuStyle(
                backgroundColor: WidgetStatePropertyAll(
                  context.viberColors.panel,
                ),
                surfaceTintColor: const WidgetStatePropertyAll(
                  Colors.transparent,
                ),
                minimumSize: menuWidth == null
                    ? null
                    : WidgetStatePropertyAll(Size(menuWidth, 0)),
                maximumSize: menuWidth == null
                    ? null
                    : WidgetStatePropertyAll(Size(menuWidth, menuHeight)),
              ),
              menuChildren: [
                for (final item in widget.items)
                  Builder(
                    builder: (itemContext) => MenuItemButton(
                      key: item.key,
                      autofocus: identical(item, focusTarget),
                      onFocusChange: (focused) {
                        if (focused) {
                          unawaited(
                            Scrollable.ensureVisible(
                              itemContext,
                              alignment: 0.5,
                            ),
                          );
                        }
                      },
                      style: ButtonStyle(
                        foregroundColor: WidgetStatePropertyAll(
                          context.viberColors.text,
                        ),
                        minimumSize: WidgetStatePropertyAll(
                          Size(0, menuItemHeight),
                        ),
                        maximumSize: WidgetStatePropertyAll(
                          Size(double.infinity, menuItemHeight),
                        ),
                      ),
                      onPressed: enabled && item.enabled
                          ? () {
                              item.onTap?.call();
                              setState(() => _value = item.value);
                              field.didChange(item.value);
                              widget.onChanged?.call(item.value);
                            }
                          : null,
                      leadingIcon: SizedBox(
                        width: 12,
                        child: item.value == field.value
                            ? Icon(
                                Icons.check,
                                size: 13,
                                color: context.viberColors.route,
                              )
                            : null,
                      ),
                      child: DefaultTextStyle(
                        style: menuTextStyle,
                        maxLines: widget.menuMaxLines,
                        overflow: TextOverflow.ellipsis,
                        child: item.child,
                      ),
                    ),
                  ),
              ],
              builder: (context, controller, _) {
                final active = _focused || controller.isOpen;
                void open() {
                  if (!controller.isOpen) controller.open();
                }

                return Semantics(
                  button: true,
                  enabled: enabled,
                  expanded: controller.isOpen,
                  // Enter and Space reach onTap; ArrowDown opens it too, as a
                  // native pop-up button does.
                  child: CallbackShortcuts(
                    bindings: {
                      if (enabled) ...{
                        const SingleActivator(LogicalKeyboardKey.arrowDown):
                            open,
                        const SingleActivator(LogicalKeyboardKey.arrowUp): open,
                      },
                    },
                    child: InkWell(
                      focusNode: _focusNode,
                      onTap: enabled
                          ? () => controller.isOpen
                                ? controller.close()
                                : controller.open()
                          : null,
                      onFocusChange: (value) {
                        if (_focused != value) setState(() => _focused = value);
                      },
                      canRequestFocus: enabled,
                      focusColor: Colors.transparent,
                      hoverColor: Colors.transparent,
                      borderRadius: ViberMetrics.controlRadius,
                      child: InputDecorator(
                        isEmpty: selected == null && widget.placeholder == null,
                        isFocused: active,
                        decoration: widget.decoration.copyWith(
                          isDense: true,
                          constraints: const BoxConstraints(
                            minHeight: ViberMetrics.controlHeight,
                          ),
                          enabled: enabled,
                          errorText:
                              widget.decoration.errorText ?? field.errorText,
                          suffixIcon: Icon(
                            controller.isOpen
                                ? Icons.arrow_drop_up
                                : Icons.arrow_drop_down,
                            size: 17,
                          ),
                          suffixIconConstraints: const BoxConstraints.tightFor(
                            width: ViberMetrics.controlHeight,
                            height: ViberMetrics.controlHeight,
                          ),
                        ),
                        child: DefaultTextStyle(
                          style:
                              Theme.of(context).textTheme.labelLarge?.copyWith(
                                color: context.viberColors.text,
                                fontWeight: FontWeight.w400,
                                height: 1,
                              ) ??
                              const TextStyle(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          child: selected == null
                              ? widget.placeholder == null &&
                                        widget.decoration.hintText != null
                                    ? const SizedBox.shrink()
                                    : Text(
                                        widget.placeholder ?? '—',
                                        style: TextStyle(
                                          color: context.viberColors.textMuted,
                                        ),
                                      )
                              : widget.selectedItemBuilder?.call(
                                      context,
                                      selected,
                                    ) ??
                                    selected.child,
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

final class StatusPill extends StatelessWidget {
  const StatusPill({required this.label, this.color, this.icon, super.key});

  final String label;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final tone = color ?? context.viberColors.verified;
    return Semantics(
      label: label,
      container: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: ViberMetrics.statusPillHeight,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tone.withValues(alpha: 0.11),
            border: Border.all(color: tone.withValues(alpha: 0.42)),
            borderRadius: ViberMetrics.pillRadius,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ViberSpacing.sm,
              vertical: ViberSpacing.xxs,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon ?? Icons.circle,
                  size: icon == null ? 6 : 12,
                  color: tone,
                ),
                const SizedBox(width: ViberSpacing.xs),
                // A pill narrower than its label wraps it instead of
                // overflowing.
                Flexible(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: tone,
                      fontSize: ViberType.utility,
                      height: 1.15,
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
  }
}

/// Compact, non-interactive state treatment. Use this beside object metadata;
/// actions belong in a separate action cluster.
final class InlineStatus extends StatelessWidget {
  const InlineStatus({required this.label, required this.color, super.key});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      container: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 6, color: color),
          const SizedBox(width: ViberSpacing.xs),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final class SectionLabel extends StatelessWidget {
  const SectionLabel({
    required this.label,
    this.count,
    this.trailing,
    super.key,
  });

  final String label;
  final int? count;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: ViberMetrics.compactRowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: ViberSpacing.lg),
        child: Row(
          children: [
            Text(
              label.toUpperCase(),
              style: Theme.of(context).textTheme.labelMedium,
            ),
            if (count case final value?) ...[
              const SizedBox(width: ViberSpacing.sm),
              Text(
                '$value',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: context.viberColors.textFaint,
                ),
              ),
            ],
            const Spacer(),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// On-demand explanation, never a container for errors or action consequences.
/// A real button and dialog make help available to mouse, keyboard and touch.
///
/// Its tooltip and spoken name are 'About {title}', so a screen reader does
/// not hear the heading's title twice. Its dialog closes with 'Close'.
final class ContextHelpButton extends StatelessWidget {
  const ContextHelpButton({
    required this.title,
    required this.message,
    required this.copy,
    this.tooltip,
    this.compact = false,
    super.key,
  });

  final String title;
  final String message;
  final AppCopy copy;
  final String? tooltip;

  /// Sized to a form label's line (24x24), so the label keeps its usual
  /// distance from its field while remaining easy to tap or click.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      tooltip: tooltip ?? copy.format('common.about', {'title': title}),
      icon: Icon(
        Icons.info_outline,
        size: compact ? 14 : 15,
        color: context.viberColors.textMuted,
      ),
      constraints: compact
          ? const BoxConstraints.tightFor(
              width: _compactWidth,
              height: CompactLabeledControl.labelLineHeight,
            )
          : const BoxConstraints.tightFor(width: 30, height: 30),
      padding: EdgeInsets.zero,
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => ViberAlertDialog(
          copy: copy,
          title: title,
          width: ViberMetrics.dialogCompactWidth,
          scrollable: true,
          content: SelectionArea(child: Text(message)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(copy('common.dismiss')),
            ),
          ],
        ),
      ),
    );
    if (!compact) return button;
    // The theme's density would otherwise shrink it below the label line.
    return SizedBox(
      width: _compactWidth,
      height: CompactLabeledControl.labelLineHeight,
      child: button,
    );
  }

  static const double _compactWidth = 24;
}

/// A title with optional background explanation. Keep operational state and
/// consequential warnings in the page body, outside this disclosure.
final class ContextHelpHeading extends StatelessWidget {
  const ContextHelpHeading({
    required this.title,
    required this.message,
    required this.copy,
    this.style,
    super.key,
  });

  final String title;
  final String message;
  final AppCopy copy;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Flexible(
        child: Text(
          title,
          style: style ?? Theme.of(context).textTheme.titleSmall,
        ),
      ),
      const SizedBox(width: 4),
      ContextHelpButton(title: title, message: message, copy: copy),
    ],
  );
}

/// Shared dialog header across the app (`routing-design-2`): 18/600 title,
/// optional (i) context help, and close × button with no decorative icon.
final class ViberDialogHeader extends StatelessWidget {
  const ViberDialogHeader({
    required this.title,
    required this.copy,
    this.help,
    this.onClose,
    this.closeEnabled = true,
    this.titleKey,
    super.key,
  });

  final String title;
  final AppCopy copy;
  final String? help;
  final VoidCallback? onClose;
  final bool closeEnabled;
  final Key? titleKey;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  key: titleKey,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              if (help case final message?) ...[
                const SizedBox(width: ViberSpacing.xs),
                ContextHelpButton(title: title, message: message, copy: copy),
              ],
            ],
          ),
        ),
        const SizedBox(width: ViberSpacing.sm),
        IconButton(
          key: const Key('dialog-close-button'),
          tooltip: copy('common.close'),
          onPressed: closeEnabled
              ? (onClose ?? () => Navigator.of(context).maybePop())
              : null,
          icon: const Icon(Icons.close, size: 17),
          constraints: const BoxConstraints.tightFor(
            width: ViberMetrics.compactControlHeight,
            height: ViberMetrics.compactControlHeight,
          ),
          padding: EdgeInsets.zero,
        ),
      ],
    );
  }
}

/// Shared AlertDialog frame (`routing-design-2`, `accounts-design-4`,
/// `network-exits-design-2`): standard insets, width classes (420 / 520 / 640),
/// consistent 18/600 header with close ×, and OverflowBar actions.
final class ViberAlertDialog extends StatelessWidget {
  const ViberAlertDialog({
    required this.copy,
    required this.title,
    required this.content,
    required this.actions,
    this.help,
    this.width = ViberMetrics.dialogStandardWidth,
    this.scrollable = false,
    this.onClose,
    this.closeEnabled = true,
    this.titleKey,
    super.key,
  });

  final AppCopy copy;
  final String title;
  final String? help;
  final Widget content;
  final List<Widget> actions;
  final double width;
  final bool scrollable;
  final VoidCallback? onClose;
  final bool closeEnabled;
  final Key? titleKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final body = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: SizedBox(width: width, child: content),
    );
    return AlertDialog(
      insetPadding: ViberDialogInsets.inset,
      titlePadding: ViberDialogInsets.title,
      contentPadding: scrollable ? EdgeInsets.zero : ViberDialogInsets.content,
      actionsPadding: ViberDialogInsets.actions,
      constraints: BoxConstraints(maxWidth: width + ViberSpacing.xl * 2),
      title: ViberDialogHeader(
        title: title,
        copy: copy,
        help: help,
        onClose: onClose,
        closeEnabled: closeEnabled,
        titleKey: titleKey,
      ),
      content: scrollable
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Divider(height: 1, color: colors.dividerSoft),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      ViberSpacing.xl,
                      ViberSpacing.md,
                      ViberSpacing.xl,
                      ViberSpacing.md,
                    ),
                    child: body,
                  ),
                ),
                Divider(height: 1, color: colors.dividerSoft),
              ],
            )
          : body,
      actionsOverflowButtonSpacing: ViberSpacing.sm,
      actions: actions,
    );
  }
}

final class PageHeading extends StatelessWidget {
  const PageHeading({
    required this.title,
    required this.help,
    required this.copy,
    this.summary,
    this.inlineSummary,
    this.trailing,
    this.onBack,
    this.backLabel,
    this.backKey,
    this.compactTitle = false,
    super.key,
  });

  final String title;
  final String help;
  final AppCopy copy;
  final String? summary;
  final String? inlineSummary;
  final Widget? trailing;
  final VoidCallback? onBack;
  final String? backLabel;
  final Key? backKey;
  final bool compactTitle;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = compactTitle || constraints.maxWidth < 520;
        final titleStyle = compact
            ? Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 16)
            : Theme.of(context).textTheme.headlineLarge;
        final titleRow = Row(
          children: [
            if (onBack != null) ...[
              IconButton(
                key: backKey,
                onPressed: onBack,
                tooltip: backLabel,
                icon: const Icon(Icons.arrow_back, size: 18),
                constraints: const BoxConstraints.tightFor(
                  width: ViberMetrics.controlHeight,
                  height: ViberMetrics.controlHeight,
                ),
                padding: EdgeInsets.zero,
              ),
              const SizedBox(width: ViberSpacing.xs),
            ],
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: titleStyle,
              ),
            ),
            const SizedBox(width: ViberSpacing.xs),
            ContextHelpButton(title: title, message: help, copy: copy),
            if (inlineSummary case final meta?) ...[
              const SizedBox(width: ViberSpacing.sm),
              Flexible(
                child: Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.viberColors.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ],
        );
        final heading = summary == null
            ? titleRow
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  titleRow,
                  const SizedBox(height: 2),
                  Text(
                    summary!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.viberColors.textMuted,
                    ),
                  ),
                ],
              );
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compactTitle ? ViberSpacing.md : ViberSpacing.lg,
            vertical: compact ? ViberSpacing.sm : ViberSpacing.md,
          ),
          child: compact && trailing != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    heading,
                    const SizedBox(height: ViberSpacing.sm),
                    trailing!,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: heading),
                    if (trailing case final action?) ...[
                      const SizedBox(width: ViberSpacing.md),
                      action,
                    ],
                  ],
                ),
        );
      },
    );
  }
}

/// One tab in [UnderlineTabBar].
final class UnderlineTabItem<T> {
  const UnderlineTabItem({
    required this.value,
    required this.label,
    this.key,
    this.icon,
    this.count,
    this.badgeText,
    this.warnCount = false,
    this.showDraftDot = false,
    this.draftDotKey,
    this.semanticsLabel,
  });

  final T value;
  final String label;
  final Key? key;
  final IconData? icon;
  final int? count;
  final String? badgeText;
  final bool warnCount;
  final bool showDraftDot;
  final Key? draftDotKey;
  final String? semanticsLabel;
}

/// Shared 32 px underline sub-page tab bar (`shell-12`), used by Approvals,
/// Scripts, and narrow Settings (600–999 px).
final class UnderlineTabBar<T> extends StatelessWidget {
  const UnderlineTabBar({
    required this.items,
    required this.selected,
    required this.onSelected,
    this.trailing,
    super.key,
  });

  final List<UnderlineTabItem<T>> items;
  final T selected;
  final ValueChanged<T> onSelected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return ColoredBox(
      color: colors.panel,
      child: SizedBox(
        height: 32,
        child: Row(
          children: [
            Expanded(
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final item in items)
                    _UnderlineTabButton<T>(
                      item: item,
                      selected: item.value == selected,
                      onPressed: () => onSelected(item.value),
                    ),
                ],
              ),
            ),
            if (trailing case final action?) ...[
              const SizedBox(width: ViberSpacing.sm),
              action,
            ],
          ],
        ),
      ),
    );
  }
}

final class _UnderlineTabButton<T> extends StatelessWidget {
  const _UnderlineTabButton({
    required this.item,
    required this.selected,
    required this.onPressed,
  });

  final UnderlineTabItem<T> item;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final badge =
        item.badgeText ?? (item.count == null ? null : '${item.count}');
    return Semantics(
      selected: selected,
      button: true,
      label:
          item.semanticsLabel ??
          (badge == null ? item.label : '${item.label}, $badge'),
      child: Material(
        color: selected ? colors.selection : Colors.transparent,
        child: InkWell(
          key: item.key,
          onTap: onPressed,
          child: Container(
            constraints: const BoxConstraints(minWidth: 76),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: selected ? colors.route : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.icon case final iconData?) ...[
                  Icon(
                    iconData,
                    size: 14,
                    color: selected ? colors.text : colors.textMuted,
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  item.label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: selected ? colors.text : colors.textMuted,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                if (badge case final countText?) ...[
                  const SizedBox(width: 5),
                  Text(
                    countText,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: item.warnCount ? colors.warning : colors.textFaint,
                      fontWeight: item.warnCount
                          ? FontWeight.w600
                          : FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
                if (item.showDraftDot) ...[
                  const SizedBox(width: 5),
                  Container(
                    key: item.draftDotKey,
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: colors.warning,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared column specification for [ViberTableHeader].
final class ViberTableColumn {
  const ViberTableColumn({
    required this.label,
    this.flex,
    this.width,
    this.numeric = false,
  }) : assert(flex != null || width != null);

  final String label;
  final int? flex;
  final double? width;
  final bool numeric;
}

/// Shared table header band (`shell-12`): square corners, `panel` background,
/// bottom `divider`, 12 px w600 `textMuted` labels, right-aligned numbers.
final class ViberTableHeader extends StatelessWidget {
  const ViberTableHeader({
    required this.columns,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.gap = 12,
    super.key,
  });

  final List<ViberTableColumn> columns;
  final EdgeInsetsGeometry padding;
  final double gap;

  static TextStyle? labelStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: context.viberColors.textMuted,
      );

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final style = labelStyle(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.panel,
        border: Border(bottom: BorderSide(color: colors.divider)),
      ),
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            for (final (index, column) in columns.indexed) ...[
              if (index > 0) SizedBox(width: gap),
              if (column.width case final width?)
                SizedBox(
                  width: width,
                  child: Text(
                    column.label,
                    textAlign: column.numeric
                        ? TextAlign.right
                        : TextAlign.left,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                )
              else
                Expanded(
                  flex: column.flex!,
                  child: Text(
                    column.label,
                    textAlign: column.numeric
                        ? TextAlign.right
                        : TextAlign.left,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

enum InlineNoticeTone { info, warning, error }

final class InlineNotice extends StatelessWidget {
  const InlineNotice({
    required this.message,
    this.error = false,
    this.tone,
    this.actionKey,
    this.actionLabel,
    this.onAction,
    this.actionEnabled = true,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.secondaryActionEnabled = true,
    this.trailing,
    this.technicalDetails,
    this.technicalDetailsLabel,
    this.onDismiss,
    this.dismissLabel = 'Close',
    super.key,
  }) : assert((actionLabel == null) == (onAction == null)),
       assert((secondaryActionLabel == null) == (onSecondaryAction == null));

  final String message;
  final bool error;
  final InlineNoticeTone? tone;
  final Key? actionKey;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool actionEnabled;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final bool secondaryActionEnabled;
  final Widget? trailing;
  final String? technicalDetails;
  final String? technicalDetailsLabel;
  final VoidCallback? onDismiss;
  final String dismissLabel;

  InlineNoticeTone get _effectiveTone =>
      tone ?? (error ? InlineNoticeTone.error : InlineNoticeTone.info);

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final effectiveTone = _effectiveTone;
    final color = switch (effectiveTone) {
      InlineNoticeTone.error => colors.danger,
      InlineNoticeTone.warning => colors.warning,
      InlineNoticeTone.info => colors.route,
    };
    final iconData = switch (effectiveTone) {
      InlineNoticeTone.error => Icons.error_outline,
      InlineNoticeTone.warning => Icons.warning_amber_rounded,
      InlineNoticeTone.info => Icons.info_outline,
    };
    return Semantics(
      liveRegion: true,
      label: message,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: ViberSpacing.lg,
          vertical: ViberSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          border: Border(
            left: BorderSide(color: color, width: 2),
            bottom: BorderSide(color: colors.dividerSoft),
          ),
        ),
        child: Builder(
          builder: (context) {
            final actionCount =
                (onAction != null ? 1 : 0) +
                (onSecondaryAction != null ? 1 : 0) +
                (trailing != null ? 1 : 0);
            final hasActions = actionCount > 0;
            final viewportWidth = MediaQuery.sizeOf(context).width;
            final compact =
                hasActions &&
                (viewportWidth < 760 ||
                    (actionCount >= 2 && viewportWidth < 960) ||
                    MediaQuery.textScalerOf(context).scale(1) > 1.25);
            final actionStyle = compact
                ? TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(0, 28),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                  )
                : null;
            final actionButton = onAction == null
                ? null
                : TextButton(
                    key: actionKey,
                    style: actionStyle,
                    onPressed: actionEnabled ? onAction : null,
                    child: Text(actionLabel!),
                  );
            final secondaryButton = onSecondaryAction == null
                ? null
                : TextButton(
                    style: actionStyle,
                    onPressed: secondaryActionEnabled
                        ? onSecondaryAction
                        : null,
                    child: Text(secondaryActionLabel!),
                  );
            final dismissButton = onDismiss == null
                ? null
                : IconButton(
                    onPressed: onDismiss,
                    tooltip: dismissLabel,
                    icon: const Icon(Icons.close, size: 14),
                    constraints: const BoxConstraints.tightFor(
                      width: ViberMetrics.controlHeight,
                      height: ViberMetrics.controlHeight,
                    ),
                    padding: EdgeInsets.zero,
                  );
            final headerRow = Row(
              crossAxisAlignment: compact
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: compact ? 2 : 0),
                  child: Icon(iconData, size: 14, color: color),
                ),
                const SizedBox(width: ViberSpacing.md),
                Expanded(
                  child: Text(
                    message,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (!compact && secondaryButton != null) ...[
                  const SizedBox(width: ViberSpacing.sm),
                  secondaryButton,
                ],
                if (!compact && actionButton != null) ...[
                  const SizedBox(width: ViberSpacing.sm),
                  actionButton,
                ],
                if (!compact && trailing != null) ...[
                  const SizedBox(width: ViberSpacing.sm),
                  trailing!,
                ],
                ?dismissButton,
              ],
            );
            final hasDetails =
                technicalDetails != null && technicalDetails!.trim().isNotEmpty;
            if (!compact && !hasDetails) return headerRow;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                headerRow,
                if (compact) ...[
                  const SizedBox(height: ViberSpacing.xs),
                  Wrap(
                    spacing: ViberSpacing.sm,
                    runSpacing: ViberSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [?actionButton, ?secondaryButton, ?trailing],
                  ),
                ],
                if (hasDetails)
                  Padding(
                    padding: const EdgeInsets.only(
                      left: 14 + ViberSpacing.md,
                      top: ViberSpacing.xs,
                    ),
                    child: CompactDisclosure(
                      label: technicalDetailsLabel ?? 'Technical details',
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: SelectableText(
                          technicalDetails!,
                          style: monoStyle.copyWith(color: colors.textMuted),
                        ),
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

final class FlowNode {
  const FlowNode({
    required this.kind,
    required this.label,
    this.detail,
    this.tone,
  });

  final String kind;
  final String label;
  final String? detail;
  final Color? tone;
}

final class FlowSpine extends StatelessWidget {
  const FlowSpine({required this.nodes, super.key});

  final List<FlowNode> nodes;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: nodes.map((node) => '${node.kind}: ${node.label}').join(', '),
      child: SizedBox(
        height: 36,
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: ViberSpacing.lg),
          scrollDirection: Axis.horizontal,
          itemCount: nodes.length,
          separatorBuilder: (context, index) => const _FlowConnector(),
          itemBuilder: (context, index) => _FlowNodeView(node: nodes[index]),
        ),
      ),
    );
  }
}

final class _FlowNodeView extends StatelessWidget {
  const _FlowNodeView({required this.node});

  final FlowNode node;

  @override
  Widget build(BuildContext context) {
    final tone = node.tone ?? context.viberColors.route;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 164),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            node.kind.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: tone,
              fontSize: ViberType.micro,
            ),
          ),
          Tooltip(
            message: node.detail ?? node.label,
            child: Text(
              node.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.viberColors.text,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final class _FlowConnector extends StatelessWidget {
  const _FlowConnector();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 18,
      child: Center(
        child: Icon(
          Icons.chevron_right,
          size: 14,
          color: context.viberColors.textFaint,
        ),
      ),
    );
  }
}

final class CenteredMessage extends StatelessWidget {
  const CenteredMessage({
    required this.icon,
    required this.title,
    this.detail,
    this.action,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: context.viberColors.textFaint),
              const SizedBox(height: ViberSpacing.sm),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (detail case final value?) ...[
                const SizedBox(height: ViberSpacing.xs),
                Text(
                  value,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (action case final value?) ...[
                const SizedBox(height: ViberSpacing.md),
                value,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Text someone copies into Terminal or a configuration file. It is one
/// bordered block in Terminal's font: a command stays on one line and scrolls
/// sideways instead of wrapping, because a wrapped command reads as two and
/// invites retyping; multi-line text keeps its own line breaks, and a cut-off
/// end fades out so it reads as scrollable. The copy button sits at the
/// block's top-right, or beside [caption] above it, and copying announces
/// [copiedLabel] once, in the verified colour.
final class CommandBlock extends StatefulWidget {
  const CommandBlock({
    required this.text,
    required this.copyTooltip,
    required this.copiedLabel,
    required this.copyFailedLabel,
    this.label,
    this.copyLabel,
    this.enabled = true,
    this.fontSize = ViberType.supporting,
    this.copyKey,
    this.textKey,
    this.onCopied,
    this.caption,
    super.key,
  });

  /// What is copied, exactly as shown.
  final String text;
  final String copyTooltip;
  final String copiedLabel;

  /// Shown under the block when the clipboard refused the text, which stays
  /// on screen to select by hand.
  final String copyFailedLabel;

  /// A small label above the block.
  final String? label;

  /// A labelled button ('Copy') in place of the copy icon. Its label turns
  /// into [copiedLabel] after copying.
  final String? copyLabel;
  final bool enabled;
  final double fontSize;
  final Key? copyKey;
  final Key? textKey;
  final VoidCallback? onCopied;

  /// What the command is, on a row above the block with the copy button at
  /// its right, so the command gets the block's whole width.
  final Widget? caption;

  @override
  State<CommandBlock> createState() => _CommandBlockState();
}

final class _CommandBlockState extends State<CommandBlock> {
  static const _confirmation = Duration(seconds: 2);

  bool _copied = false;
  bool _failed = false;
  Timer? _reset;
  final _scroll = ScrollController();

  /// More of the text lies past the block's right edge.
  bool _cutOff = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_measure);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didUpdateWidget(covariant CommandBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _reset?.cancel();
      _copied = false;
      _failed = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    }
  }

  @override
  void dispose() {
    _reset?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _measure() {
    if (!mounted || !_scroll.hasClients) return;
    final cutOff = _scroll.position.extentAfter > 0.5;
    if (cutOff != _cutOff) setState(() => _cutOff = cutOff);
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.text));
      if (!mounted) return;
      _reset?.cancel();
      _reset = Timer(_confirmation, () {
        if (mounted) setState(() => _copied = false);
      });
      setState(() {
        _copied = true;
        _failed = false;
      });
      widget.onCopied?.call();
    } on Object {
      if (!mounted) return;
      setState(() {
        _copied = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final onCopy = widget.enabled ? () => unawaited(_copy()) : null;
    final copyLabel = widget.copyLabel;
    final Widget button = copyLabel != null
        ? Tooltip(
            message: widget.copyTooltip,
            child: TextButton.icon(
              key: widget.copyKey,
              onPressed: onCopy,
              style: _copied
                  ? TextButton.styleFrom(foregroundColor: colors.verified)
                  : null,
              icon: Icon(_copied ? Icons.check : Icons.copy, size: 13),
              label: Text(_copied ? widget.copiedLabel : copyLabel),
            ),
          )
        : IconButton(
            key: widget.copyKey,
            onPressed: onCopy,
            tooltip: widget.copyTooltip,
            icon: Icon(
              _copied ? Icons.check : Icons.copy,
              size: 14,
              color: _copied ? colors.verified : null,
            ),
            constraints: const BoxConstraints.tightFor(
              width: ViberMetrics.controlHeight,
              height: ViberMetrics.controlHeight,
            ),
            padding: EdgeInsets.zero,
          );
    final caption = widget.caption;
    Widget text = SingleChildScrollView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      child: Container(
        constraints: const BoxConstraints(
          minHeight: ViberMetrics.controlHeight,
        ),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(
          horizontal: ViberSpacing.md,
          vertical: ViberSpacing.sm,
        ),
        child: SelectableText(
          widget.text,
          key: widget.textKey,
          style: monoStyle.copyWith(
            fontSize: widget.fontSize,
            color: widget.enabled ? colors.text : colors.textFaint,
          ),
        ),
      ),
    );
    if (_cutOff) {
      text = ShaderMask(
        key: const Key('command-block-fade'),
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) {
          final fade = bounds.width <= 0 ? 0.0 : 28 / bounds.width;
          return LinearGradient(
            colors: const [Colors.black, Colors.black, Colors.transparent],
            stops: [0, (1 - fade).clamp(0, 1), 1],
          ).createShader(bounds);
        },
        child: text,
      );
    }
    final block = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.rail,
        border: Border.all(color: colors.divider),
        borderRadius: ViberMetrics.controlRadius,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                _measure();
                return false;
              },
              child: text,
            ),
          ),
          // The icon form says 'Copied' beside the icon; a labelled button
          // says it on itself.
          if (_copied && copyLabel == null)
            Padding(
              padding: const EdgeInsets.only(
                left: ViberSpacing.xs,
                top: ViberSpacing.sm,
              ),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  widget.copiedLabel,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.verified,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          if (caption == null)
            if (copyLabel != null)
              Semantics(liveRegion: _copied, child: button)
            else
              button,
        ],
      ),
    );
    return Semantics(
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.label case final label?) ...[
            Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: ViberSpacing.xs),
          ],
          if (caption != null) ...[
            Row(
              children: [
                Expanded(child: caption),
                const SizedBox(width: ViberSpacing.md),
                if (copyLabel != null)
                  Semantics(liveRegion: _copied, child: button)
                else
                  button,
              ],
            ),
            const SizedBox(height: ViberSpacing.xs),
          ],
          block,
          if (_failed)
            Padding(
              padding: const EdgeInsets.only(top: ViberSpacing.xs),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  widget.copyFailedLabel,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.danger),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A chevron and a muted label that show or hide [child] below them, for
/// details most people never need. Every 'Technical details' uses it (error
/// notices, the start-up failure, approval cards, the Terminal card), and so
/// does the certificate's 'Certificate details'.
final class CompactDisclosure extends StatefulWidget {
  const CompactDisclosure({
    required this.label,
    required this.child,
    this.initiallyExpanded = false,
    this.toggleKey,
    this.alignment = Alignment.centerLeft,
    super.key,
  });

  final String label;
  final Widget child;

  /// Where the toggle sits; centred under a centred message.
  final AlignmentGeometry alignment;

  /// Open when first shown. Give the disclosure a new key to open it again
  /// when what calls for it changes.
  final bool initiallyExpanded;
  final Key? toggleKey;

  @override
  State<CompactDisclosure> createState() => _CompactDisclosureState();
}

final class _CompactDisclosureState extends State<CompactDisclosure> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  void didUpdateWidget(covariant CompactDisclosure oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.initiallyExpanded && widget.initiallyExpanded) {
      _expanded = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: widget.alignment,
          child: Semantics(
            button: true,
            expanded: _expanded,
            child: InkWell(
              key: widget.toggleKey,
              borderRadius: ViberMetrics.controlRadius,
              onTap: () => setState(() => _expanded = !_expanded),
              child: SizedBox(
                height: ViberMetrics.controlHeight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _expanded ? Icons.expand_more : Icons.chevron_right,
                      size: 15,
                      color: colors.textFaint,
                    ),
                    const SizedBox(width: 3),
                    Flexible(
                      child: Text(
                        widget.label,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: ViberSpacing.xs),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_expanded) widget.child,
      ],
    );
  }
}

/// Asks before an editor throws away work that hasn't been saved: 'Discard
/// changes to {name}?'.
/// 'Keep editing' is the default and has focus, and Escape or a click outside
/// keeps editing too, so only an explicit Discard returns true. Call it only
/// when something has changed.
///
/// Drafts inside a page don't use it: they live in the controller and
/// survive leaving the page instead.
Future<bool> confirmDiscardChanges(
  BuildContext context, {
  required AppCopy copy,
  required String name,
  String? title,
  String? body,
}) async {
  final discard = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('discard-changes-dialog'),
      title: Text(title ?? copy.format('discard.title', {'name': name})),
      content: Text(body ?? copy('discard.body')),
      actions: [
        TextButton(
          key: const Key('discard-changes-keep'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(copy('discard.keep')),
        ),
        FilledButton(
          key: const Key('discard-changes-discard'),
          style: dangerFilledButtonStyle(context),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(copy('discard.confirm')),
        ),
      ],
    ),
  );
  return discard ?? false;
}

/// One routing set still pointing at an older revision of a script or network
/// exit, displayed in [showUpdateUsedInRoutingSetsSheet].
final class OutdatedRoutingSetTarget {
  const OutdatedRoutingSetTarget({
    required this.environmentId,
    required this.environmentName,
    required this.oldRevisions,
    this.detail,
  });

  final String environmentId;
  final String environmentName;
  final List<int> oldRevisions;
  final String? detail;
}

/// Shared post-save sheet telling the user which routing sets still run an
/// older version of a published script (`scripts-1`/`scripts-3`) or network
/// exit (`network-exits-1`), with one action per routing set and a clear
/// "Keep version {old}" dismissal.
///
/// Returns the chosen `environmentId` to update, or `null` when the user
/// keeps the older version.
Future<String?> showUpdateUsedInRoutingSetsSheet(
  BuildContext context, {
  required AppCopy copy,
  required int publishedRevision,
  required List<OutdatedRoutingSetTarget> targets,
  String? whatChangedNote,
  Key dialogKey = const Key('update-used-in-routing-sets-dialog'),
}) async {
  if (targets.isEmpty) return null;
  final setsText = targets.map((t) => t.environmentName).join(', ');
  final oldestRevision = targets
      .expand((t) => t.oldRevisions)
      .reduce((a, b) => a < b ? a : b);
  return showDialog<String>(
    context: context,
    builder: (context) {
      final colors = context.viberColors;
      return AlertDialog(
        key: dialogKey,
        title: Text(
          copy.format('update_used.title', {'revision': publishedRevision}),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: ViberMetrics.dialogStandardWidth,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                copy.format('update_used.body', {
                  'revision': publishedRevision,
                  'sets': setsText,
                  'old': oldestRevision,
                }),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (whatChangedNote != null && whatChangedNote.isNotEmpty) ...[
                const SizedBox(height: ViberSpacing.sm),
                Text(
                  whatChangedNote,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.textMuted),
                ),
              ],
              const SizedBox(height: ViberSpacing.md),
              for (final target in targets) ...[
                Container(
                  key: Key('update-used-row-${target.environmentId}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                    color: colors.panelRaised,
                    border: Border.all(color: colors.dividerSoft),
                    borderRadius: ViberMetrics.controlRadius,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              target.environmentName,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            Text(
                              target.detail ??
                                  copy.format('update_used.row_version', {
                                    'versions': target.oldRevisions
                                        .map(
                                          (r) => copy.format(
                                            'common.revision',
                                            {'revision': r},
                                          ),
                                        )
                                        .join(', '),
                                  }),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.textMuted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: ViberSpacing.sm),
                      OutlinedButton(
                        key: Key('update-used-action-${target.environmentId}'),
                        onPressed: () =>
                            Navigator.of(context).pop(target.environmentId),
                        child: Text(
                          copy.format('update_used.action', {
                            'set': target.environmentName,
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('update-used-keep'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              copy.format('update_used.keep', {'old': oldestRevision}),
            ),
          ),
        ],
      );
    },
  );
}

/// Shared full-screen editor chrome for both Message scripts and Account rules
/// (`scripts-design-5`): icon + script name (`headlineSmall`) + muted subtitle
/// + close button (calling `Navigator.maybePop`), optional scope strip,
/// `InlineNotice` error bar, body, and responsive footer (`Cancel · test
/// controls · primary`, wrapping test controls above Cancel + primary below
/// 440 px).
final class ScriptEditorFrame extends StatelessWidget {
  const ScriptEditorFrame({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    required this.cancelButton,
    required this.primaryButton,
    required this.closeTooltip,
    this.subtitle,
    this.headerExtra,
    this.scopeStrip,
    this.errorBanner,
    this.footerNotice,
    this.testControls = const [],
    this.closeKey,
    this.onClose,
  });

  final IconData icon;
  final Widget title;
  final String? subtitle;
  final Widget? headerExtra;
  final Widget? scopeStrip;
  final Widget? errorBanner;
  final Widget body;
  final Widget? footerNotice;
  final Widget cancelButton;
  final List<Widget> testControls;
  final Widget primaryButton;
  final String closeTooltip;
  final Key? closeKey;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: colors.panel,
                border: Border(bottom: BorderSide(color: colors.divider)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: colors.route),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        title,
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.textMuted),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (headerExtra != null) ...[
                    const SizedBox(width: 10),
                    headerExtra!,
                  ],
                  const SizedBox(width: 4),
                  IconButton(
                    key: closeKey,
                    tooltip: closeTooltip,
                    onPressed:
                        onClose ?? () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            ?scopeStrip,
            if (errorBanner != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: errorBanner!,
              ),
            Expanded(child: body),
            if (footerNotice != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: footerNotice!,
              ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: colors.panel,
                border: Border(top: BorderSide(color: colors.divider)),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 440 && testControls.isNotEmpty) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: testControls,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [cancelButton, primaryButton],
                        ),
                      ],
                    );
                  }
                  return Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [cancelButton, ...testControls, primaryButton],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact horizontal directory strip shown below 680 px in Scripts (`scripts-7`)
/// so narrow windows keep the detail pane full height instead of losing 190 px
/// to a vertical list band.
final class CompactDirectoryStrip extends StatelessWidget {
  const CompactDirectoryStrip({super.key, required this.items});

  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.panel,
        border: Border(bottom: BorderSide(color: colors.divider)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          children: [
            for (var index = 0; index < items.length; index++) ...[
              if (index > 0) const SizedBox(width: 6),
              items[index],
            ],
          ],
        ),
      ),
    );
  }
}

/// Visual tone for an [InlineConfirmation] bar.
enum InlineConfirmationTone { warning, danger, neutral }

/// Shared full-width inline confirmation bar used inside approval cards and
/// rule banners (`approvals-design-2`).
///
/// Places action buttons trailing at 560 px and up and wraps them below the
/// copy on narrower widths. Always uses the theme [FilledButton] (switching to
/// the danger style only when [destructive] is true) paired with a [TextButton]
/// cancel action, and keeps live-region semantics for assistive technologies.
final class InlineConfirmation extends StatelessWidget {
  const InlineConfirmation({
    required this.tone,
    required this.icon,
    required this.title,
    required this.detail,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.onConfirm,
    required this.onCancel,
    this.extra,
    this.busy = false,
    this.destructive = false,
    this.bordered = true,
    this.confirmKey,
    this.cancelKey,
    this.containerKey,
    super.key,
  });

  final InlineConfirmationTone tone;
  final IconData icon;
  final String title;
  final String detail;
  final Widget? extra;
  final String confirmLabel;
  final String cancelLabel;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;
  final bool busy;
  final bool destructive;
  final bool bordered;
  final Key? confirmKey;
  final Key? cancelKey;
  final Key? containerKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.viberColors;
    final (background, borderColor, iconColor) = switch (tone) {
      InlineConfirmationTone.warning => (
        colors.warning.withValues(alpha: 0.08),
        colors.warning.withValues(alpha: 0.38),
        colors.warning,
      ),
      InlineConfirmationTone.danger => (
        colors.danger.withValues(alpha: 0.08),
        colors.danger.withValues(alpha: 0.38),
        colors.danger,
      ),
      InlineConfirmationTone.neutral => (
        colors.selection,
        colors.divider,
        colors.textMuted,
      ),
    };
    final textColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 2),
        Text(detail, style: Theme.of(context).textTheme.bodySmall),
        if (extra case final extraWidget?) ...[
          const SizedBox(height: 6),
          extraWidget,
        ],
      ],
    );
    final buttons = Wrap(
      spacing: 7,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton(
          key: cancelKey,
          onPressed: busy ? null : onCancel,
          child: Text(cancelLabel),
        ),
        FilledButton(
          key: confirmKey,
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: colors.danger,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                )
              : null,
          onPressed: busy ? null : onConfirm,
          child: busy
              ? SizedBox.square(
                  dimension: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    color: destructive
                        ? Theme.of(context).colorScheme.onError
                        : Theme.of(context).colorScheme.onPrimary,
                  ),
                )
              : Text(confirmLabel),
        ),
      ],
    );
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        key: containerKey,
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        decoration: BoxDecoration(
          color: background,
          border: bordered ? Border.all(color: borderColor) : null,
          borderRadius: bordered ? ViberMetrics.surfaceRadius : null,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final header = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(icon, size: 15, color: iconColor),
                ),
                const SizedBox(width: 8),
                Expanded(child: textColumn),
              ],
            );
            if (constraints.maxWidth >= 560) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: header),
                  const SizedBox(width: 10),
                  buttons,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                header,
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(left: 23),
                  child: buttons,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
