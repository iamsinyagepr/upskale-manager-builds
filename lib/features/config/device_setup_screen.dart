import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/edition.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../widgets/app_input.dart';
import '../../widgets/page_body.dart';
import '../../widgets/states.dart';
import '../control_plane/device_pairing_screen.dart';

/// What this device is, asked once when it is set up.
///
/// **The question that removes passwords from a counter.** The app used to ask
/// who you are before it would do anything, which is the right question for a
/// phone and the wrong one for a fixture: a till sits on one counter in one
/// shop and is used by whoever is on shift. Asking it for an email meant every
/// expired session became somebody's drive to a shop to type a password in.
///
/// Answered here instead: the device says what it is, and a counter then only
/// ever asks for four digits. The other three are somebody's own device and
/// carry somebody's own credential, which is the right trade for those.
///
/// Asked after the server and before any sign-in, because the answer decides
/// which sign-in there is.
class DeviceSetupScreen extends ConsumerStatefulWidget {
  const DeviceSetupScreen({super.key});

  @override
  ConsumerState<DeviceSetupScreen> createState() => _DeviceSetupScreenState();
}

class _DeviceSetupScreenState extends ConsumerState<DeviceSetupScreen> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final config = ref.watch(appConfigProvider);

    // Role first, then the shop - and only for the roles that need one before
    // anybody signs in.
    if (config.deviceRole == null) return _roles(palette, config);
    return _StorePicker(role: config.deviceRole!);
  }

  Widget _roles(AppPalette palette, AppConfig config) => Scaffold(
    backgroundColor: palette.bg,
    body: SafeArea(
      child: PageBody(
        maxWidth: 560,
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        child: ListView(
          children: [
            Text(
              'What is this device?',
              style: AppText.title.copyWith(color: palette.text),
            ),
            const SizedBox(height: 6),
            Text(
              config.merchantName ?? config.baseUrl,
              style: AppText.micro.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 4),
            Text(
              'Asked once. It decides how people sign in here, and it can be '
              'changed later from the server screen.',
              style: AppText.label.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 20),

            // **The way to the server, from the first screen there is.**
            //
            // This question now comes before sign-in, and "Change server" used
            // to live on the sign-in screen - so a fresh install that was
            // pointed at the wrong backend had nowhere to say so. A device
            // being set up is exactly when the URL is most likely wrong.
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const DevicePairingScreen(),
                  ),
                ),
                child: Text(
                  'Change server',
                  style: AppText.label.copyWith(color: AppColors.primary),
                ),
              ),
            ),
            const SizedBox(height: 8),

            // A driver's phone is the Upskale Driver app's job, not this one's.
            for (final role in DeviceRole.offeredIn(AppEdition.current))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  onTap: () =>
                      ref.read(appConfigProvider.notifier).setDeviceRole(role),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: palette.card,
                      border: palette.edge,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(_icon(role), color: AppColors.primary),
                            const SizedBox(width: 10),
                            Text(
                              role.label,
                              style: AppText.bodyStrong.copyWith(
                                color: palette.text,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          role.detail,
                          style: AppText.label.copyWith(color: palette.text2),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  IconData _icon(DeviceRole role) => switch (role) {
    DeviceRole.counter => Icons.point_of_sale,
    DeviceRole.kitchen => Icons.soup_kitchen,
    DeviceRole.coordinator => Icons.headset_mic_outlined,
    DeviceRole.driver => Icons.delivery_dining,
    DeviceRole.manager => Icons.tune,
  };
}

/// Which shop this counter sits in.
///
/// **Unauthenticated, because there is no credential yet and there cannot
/// be**: the access code that will eventually sign somebody in is per store,
/// so the store has to be known first. Reads `GET /manager/stores` rather
/// than the customer catalogue — a shop nobody has geocoded yet still needs a
/// till, and the customer list would hide exactly that one. See
/// [Backend.setupStores].
class _StorePicker extends ConsumerStatefulWidget {
  const _StorePicker({required this.role});

  final DeviceRole role;

  @override
  ConsumerState<_StorePicker> createState() => _StorePickerState();
}

class _StorePickerState extends ConsumerState<_StorePicker> {
  final _search = TextEditingController();
  List<Store>? _stores;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final page = await ref
          .read(backendProvider)
          .setupStores(query: _search.text.trim());
      if (mounted) setState(() => _stores = page.data);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final stores = _stores;

    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        child: PageBody(
          maxWidth: 560,
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.role == DeviceRole.kitchen
                          ? 'Which kitchen is this?'
                          : 'Which shop is this till in?',
                      style: AppText.title.copyWith(color: palette.text),
                    ),
                  ),
                  TextButton(
                    // The way back out of a wrong answer, before it is one.
                    // Back to the role list rather than straight to
                    // manager: somebody who picked the wrong one wants to pick
                    // again, not to be handed a third thing.
                    onPressed: () =>
                        ref.read(appConfigProvider.notifier).clearDeviceRole(),
                    child: Text(
                      'Change',
                      style: AppText.micro.copyWith(color: palette.text2),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                widget.role == DeviceRole.kitchen
                    ? 'The screen stays here. Cooks unlock it with their '
                          'access code.'
                    : 'The device stays here. Staff take it over with their '
                          'access code.',
                style: AppText.label.copyWith(color: palette.text2),
              ),
              const SizedBox(height: 16),

              AppInput(
                controller: _search,
                placeholder: 'Search shops',
                fill: palette.card,
                onChanged: (_) => _load(),
              ),
              const SizedBox(height: 12),

              Expanded(
                child: _error != null
                    ? ErrorState(error: _error!, onRetry: _load)
                    : stores == null
                    ? const Loading()
                    : stores.isEmpty
                    ? const EmptyState(
                        title: 'No shops',
                        detail: 'Nothing on this server matches that.',
                      )
                    : ListView.separated(
                        itemCount: stores.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, i) => _StoreRow(
                          store: stores[i],
                          onPick: () => ref
                              .read(appConfigProvider.notifier)
                              .setStore(stores[i].id),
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

class _StoreRow extends StatelessWidget {
  const _StoreRow({required this.store, required this.onPick});

  final Store store;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final where = [
      if ((store.addressLine1 ?? '').isNotEmpty) store.addressLine1!,
      if ((store.city ?? '').isNotEmpty) store.city!,
    ].join(', ');

    return InkWell(
      onTap: onPick,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    store.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                  if (where.isNotEmpty)
                    Text(
                      // Two shops in a chain share a name and differ by
                      // street. Setting up the wrong one is a mistake nobody
                      // notices until the takings land in another branch.
                      where,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.micro.copyWith(color: palette.text2),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: palette.text2),
          ],
        ),
      ),
    );
  }
}
