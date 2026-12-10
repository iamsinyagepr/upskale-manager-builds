import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';

/// A fully rounded field on the card colour — `Input.tsx`.
///
/// No border, no label, no floating hint: the reference app puts the whole
/// affordance in the shape and the placeholder, and a Material `OutlineInput`
/// beside it would look like a different app.
class AppInput extends StatelessWidget {
  const AppInput({
    super.key,
    this.controller,
    this.placeholder,
    this.onChanged,
    this.onSubmitted,
    this.obscure = false,
    this.keyboardType,
    this.textInputAction,
    this.autofocus = false,
    this.enabled = true,
    this.maxLines = 1,
    this.fill,
    this.padding = const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
    this.inputFormatters,
    this.autofillHints,
    this.focusNode,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? placeholder;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool obscure;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool autofocus;
  final bool enabled;
  final int maxLines;

  /// Defaults to the card colour. Screens that sit *on* a card pass the page
  /// colour instead, which is what `BG(theme.bg)` does at those call sites.
  final Color? fill;

  final EdgeInsets padding;
  final List<TextInputFormatter>? inputFormatters;
  final Iterable<String>? autofillHints;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    // A card-filled field sits on the page and needs the hairline edge to be
    // seen; one filled with the recessed colour (on a card) shows already.
    final resting = (fill ?? palette.card) == palette.card
        ? palette.edgeSide
        : BorderSide.none;
    return TextField(
      controller: controller,
      focusNode: focusNode,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      obscureText: obscure,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      autofocus: autofocus,
      enabled: enabled,
      maxLines: obscure ? 1 : maxLines,
      inputFormatters: inputFormatters,
      autofillHints: autofillHints,
      cursorColor: AppColors.primary,
      style: AppText.body.copyWith(color: palette.text),
      decoration: InputDecoration(
        hintText: placeholder,
        hintStyle: AppText.body.copyWith(color: palette.hint),
        filled: true,
        fillColor: fill ?? palette.card,
        contentPadding: padding,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: resting,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: resting,
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: resting,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.primary, width: 2),
        ),
      ),
    );
  }
}
