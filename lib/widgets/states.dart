import 'package:flutter/material.dart';

import '../core/backend/api_exception.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';
import 'app_button.dart';
import 'state_art.dart';

export 'state_art.dart' show EmptyArt;

/// Whatever hasn't arrived yet, as the console shows it: the loading
/// animation (LoadingDots — three yellow balls bouncing), page-sized by
/// default, smaller for a [size] inside a panel or a dialog. Still when the
/// device asks for no animations.
class Loading extends StatelessWidget {
  const Loading({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Loading',
    child: LoadingDots(size: size < 36 ? size : 46),
  );
}

/// A failed call, with the way out.
///
/// The message comes from [ApiException.displayMessage], which is written for
/// the person at the till: whether to retry, wait, or fetch somebody.
class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    required this.error,
    this.onRetry,
    this.compact = false,
  });

  final Object error;
  final VoidCallback? onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final api = error is ApiException ? error as ApiException : null;
    final message = api?.displayMessage ?? 'Something went wrong.';

    // A 404 on a route the backend has not built yet is the single most likely
    // failure while the Go work is outstanding, and "Not found" tells nobody
    // anything. Name it.
    final unbuilt = api != null && api.isNotFound;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: (compact ? AppText.body : AppText.bodyStrong).copyWith(
                color: palette.text,
              ),
            ),
            if (unbuilt) ...[
              const SizedBox(height: 8),
              Text(
                'This part of the server may not be deployed yet.',
                textAlign: TextAlign.center,
                style: AppText.label.copyWith(color: palette.text2),
              ),
            ],
            if (api != null && api.fields.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final entry in api.fields.entries)
                Text(
                  '${entry.key}: ${entry.value}',
                  textAlign: TextAlign.center,
                  style: AppText.label.copyWith(color: palette.text2),
                ),
            ],
            if (onRetry != null) ...[
              const SizedBox(height: 20),
              AppButton(
                label: 'Try again',
                onPressed: onRetry,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Nothing here, and why, under a small looping scene as the console's
/// empty states have (EmptyArt). The scene is picked from the words unless
/// [art] names one.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    this.detail,
    this.action,
    this.art,
  });

  final String title;
  final String? detail;
  final Widget? action;
  final EmptyArt? art;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyArtView(art: art ?? EmptyArt.guess('$title ${detail ?? ''}')),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppText.bodyStrong.copyWith(color: palette.text),
            ),
            if (detail != null) ...[
              const SizedBox(height: 8),
              Text(
                detail!,
                textAlign: TextAlign.center,
                style: AppText.label.copyWith(color: palette.text2),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

/// A short message across the bottom of the screen, for something that
/// happened rather than something that failed.
void showToast(BuildContext context, String message, {bool isError = false}) {
  final palette = AppPalette.of(context);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: AppText.bodyStrong.copyWith(
            color: isError ? AppColors.inkOn(AppColors.error) : palette.text,
          ),
        ),
        backgroundColor: isError ? AppColors.error : AppColors.secondary,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
}
