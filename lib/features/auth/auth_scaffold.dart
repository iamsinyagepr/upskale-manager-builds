import 'package:flutter/material.dart';

import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';

/// The layout every gate screen shares — `AuthWrapper.tsx`.
///
/// A photograph fills the left half on a tablet and is dropped entirely on a
/// phone, where there is no room for it beside a form. The card holds a title,
/// whatever fields the screen needs, one green button, and a line of
/// explanation under it.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.image,
    required this.buttonLabel,
    required this.info,
    required this.onSubmit,
    required this.fields,
    this.loading = false,
    this.onCancelLoading,
    this.onBack,
    this.error,
    this.footer,
  });

  final String image;
  final String buttonLabel;
  final String info;
  final VoidCallback? onSubmit;

  /// The inputs, in order. Kept as a list rather than a single field because
  /// the sign-in screen needs two and the store picker needs none.
  final List<Widget> fields;

  final bool loading;

  /// A way out of a spinner that is not going to stop.
  ///
  /// The reference app puts "Cancel Loading" under its spinner, which looks
  /// like a workaround and is in fact the right call: the alternative on a
  /// misconfigured backend is a till nobody can use without force-quitting it.
  final VoidCallback? onCancelLoading;

  final VoidCallback? onBack;
  final String? error;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);

    final form = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (onBack != null)
              Align(
                alignment: Alignment.centerLeft,
                child: BackButton2(onPressed: onBack!),
              ),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: palette.card,
                border: palette.edge,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'UPSKALE MANAGER',
                    textAlign: TextAlign.center,
                    style: AppText.title.copyWith(
                      color: palette.text,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (loading)
                    Column(
                      children: [
                        const SizedBox(
                          height: 44,
                          width: 44,
                          child: CircularProgressIndicator(
                            strokeWidth: 4,
                            valueColor: AlwaysStoppedAnimation(
                              AppColors.primary,
                            ),
                          ),
                        ),
                        if (onCancelLoading != null) ...[
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: onCancelLoading,
                            child: Text(
                              'Cancel',
                              style: AppText.body.copyWith(color: palette.text),
                            ),
                          ),
                        ],
                      ],
                    )
                  else ...[
                    for (final field in fields) ...[
                      field,
                      const SizedBox(height: 20),
                    ],
                    if (error != null) ...[
                      Text(
                        error!,
                        textAlign: TextAlign.center,
                        style: AppText.label.copyWith(color: AppColors.error),
                      ),
                      const SizedBox(height: 20),
                    ],
                    AppButton(
                      label: buttonLabel,
                      onPressed: onSubmit,
                      expand: true,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      info,
                      textAlign: TextAlign.center,
                      style: AppText.body.copyWith(color: palette.text2),
                    ),
                    if (footer != null) ...[
                      const SizedBox(height: 12),
                      footer!,
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (r.isPhone) return Center(child: form);

    return Row(
      children: [
        Expanded(
          child: Image.asset(image, fit: BoxFit.cover, height: double.infinity),
        ),
        Expanded(child: Center(child: form)),
      ],
    );
  }
}
