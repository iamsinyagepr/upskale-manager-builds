import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../edition.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import 'app_updater.dart';

/// Wraps the whole app (MaterialApp.builder): a small card over the screen
/// when a newer version is out, and every touch reported to the updater so a
/// shop device only installs by itself while nobody is using it.
class UpdateLayer extends ConsumerWidget {
  const UpdateLayer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(appUpdaterProvider);
    final show =
        update.hasUpdate &&
        !update.dismissed &&
        update.phase != UpdatePhase.idle &&
        update.phase != UpdatePhase.checking;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => ref.read(appUpdaterProvider.notifier).touched(),
      child: Stack(
        children: [
          child,
          if (show)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: SafeArea(
                top: false,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: _UpdateCard(update: update),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _UpdateCard extends ConsumerWidget {
  const _UpdateCard({required this.update});

  final UpdateState update;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final updater = ref.read(appUpdaterProvider.notifier);
    final release = update.release!;
    final byItself =
        AppEdition.current != AppEdition.driver &&
        (update.device?.silent ?? false);

    final (String line, String? action) = switch (update.phase) {
      UpdatePhase.downloading => (
        'Downloading version ${release.versionName}… '
            '${(update.progress * 100).round()}%',
        null,
      ),
      UpdatePhase.installing => (
        'Installing version ${release.versionName}…',
        null,
      ),
      UpdatePhase.failed => (
        update.error ?? 'The update didn\'t install.',
        'Try again',
      ),
      UpdatePhase.ready when byItself => (
        'Version ${release.versionName} installs by itself when the screen '
            'is left alone, or now.',
        'Update now',
      ),
      _ => (
        'Version ${release.versionName} is out. The app closes and reopens '
            'updated.',
        'Update',
      ),
    };

    return Material(
      color: palette.card,
      elevation: 6,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          border: palette.edge,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            const Icon(Icons.system_update, color: AppColors.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    line,
                    style: AppText.label.copyWith(color: palette.text),
                  ),
                  if (update.phase == UpdatePhase.downloading) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: update.progress,
                      color: AppColors.primary,
                      backgroundColor: palette.bg2,
                    ),
                  ],
                ],
              ),
            ),
            if (action != null) ...[
              TextButton(
                onPressed: updater.dismiss,
                child: Text(
                  'Later',
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              ),
              TextButton(
                onPressed: updater.install,
                child: Text(
                  action,
                  style: AppText.labelStrong.copyWith(color: AppColors.primary),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The account screen's "App" card: the version, how updates arrive on this
/// device, and a way to check now.
class AppVersionCard extends ConsumerWidget {
  const AppVersionCard({super.key, required this.isAdmin, required this.card});

  final bool isAdmin;

  /// The screen's own card, given a title and its lines.
  final Widget Function(String title, List<Widget> children) card;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!AppUpdater.supported) return const SizedBox.shrink();
    final palette = AppPalette.of(context);
    final update = ref.watch(appUpdaterProvider);
    final updater = ref.read(appUpdaterProvider.notifier);
    final device = update.device;
    final muted = AppText.label.copyWith(color: palette.text2);

    final how = device == null
        ? null
        : device.deviceOwner && AppEdition.current != AppEdition.driver
        ? 'Updates install by themselves when the screen is left alone.'
        : device.silent
        ? 'Updates install when you tap Update.'
        : 'Updates ask Android before they install.';

    return card('App', [
      Text(
        '${AppEdition.current.title}'
        '${device == null ? '' : ' ${device.versionName}'}',
        style: AppText.body.copyWith(color: palette.text),
      ),
      if (how != null) ...[const SizedBox(height: 2), Text(how, style: muted)],
      if (update.error != null) ...[
        const SizedBox(height: 6),
        Text(update.error!, style: muted.copyWith(color: AppColors.error)),
      ],
      const SizedBox(height: 4),
      Wrap(
        spacing: 4,
        children: [
          if (update.hasUpdate && update.phase != UpdatePhase.downloading)
            TextButton(
              onPressed: updater.install,
              child: Text(
                'Update to ${update.release!.versionName}',
                style: AppText.labelStrong.copyWith(color: AppColors.primary),
              ),
            )
          else
            TextButton(
              onPressed: update.phase == UpdatePhase.checking
                  ? null
                  : () => updater.check(asked: true),
              child: Text(
                update.phase == UpdatePhase.checking
                    ? 'Checking…'
                    : update.checkedAt != null && !update.hasUpdate
                    ? 'Up to date · check again'
                    : 'Check for updates',
                style: AppText.label.copyWith(color: AppColors.primary),
              ),
            ),
          // A device owner app can't be uninstalled; this is the way back.
          if (isAdmin && (device?.deviceOwner ?? false))
            TextButton(
              onPressed: updater.leaveDeviceOwner,
              child: Text('Stop silent updates', style: muted),
            ),
        ],
      ),
    ]);
  }
}
