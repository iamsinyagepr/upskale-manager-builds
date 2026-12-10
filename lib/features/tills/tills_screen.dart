import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../models/shift.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/page_body.dart';
import '../../widgets/states.dart';
import '../admin/shift_history_panel.dart';

/// Open this long and a till is hanging, not just busy: somebody forgot to
/// cash up. The console's HANGING_AFTER_MS, the same twelve hours.
const hangingAfter = Duration(hours: 12);

/// Every shop the owner can see, for the picker.
final tillStoresProvider = FutureProvider.autoDispose<List<Store>>((ref) async {
  final page = await ref.watch(backendProvider).adminStores(limit: 100);
  return page.data;
});

/// One shop's shifts, open and closed: both halves of this screen read it.
final storeShiftsProvider = FutureProvider.autoDispose.family<List<Shift>, String>(
  (ref, storeId) => ref.watch(backendProvider).shifts(storeId),
);

/// The owner's view of the tills: which are open right now (and which of
/// those were never cashed up), then every handover before.
///
/// **The live half first.** A till open for half a day is a drawer nobody
/// counted, and the person who can do something about it is the owner. The
/// history is the record behind it: who worked, when, what they took.
class TillsScreen extends ConsumerStatefulWidget {
  const TillsScreen({super.key});

  @override
  ConsumerState<TillsScreen> createState() => _TillsScreenState();
}

class _TillsScreenState extends ConsumerState<TillsScreen> {
  String? _storeId;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final stores = ref.watch(tillStoresProvider);

    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        child: stores.when(
          loading: () => const Loading(),
          error: (e, _) => ErrorState(
            error: e is ApiException ? e.displayMessage : '$e',
            onRetry: () => ref.invalidate(tillStoresProvider),
          ),
          data: (list) {
            if (list.isEmpty) {
              return const EmptyState(
                title: 'No shops yet',
                detail: 'Add a shop in Tillset, and its tills show up here.',
              );
            }
            final store = list.firstWhere(
              (s) => s.id == _storeId,
              orElse: () => list.first,
            );
            return PageBody(
              maxWidth: 760,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: RefreshIndicator(
                onRefresh: () async => ref.invalidate(storeShiftsProvider(store.id)),
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 96),
                  children: [
                    Row(
                      children: [
                        Text('Tills', style: AppText.title.copyWith(color: palette.text)),
                        const Spacer(),
                        if (list.length > 1)
                          _StorePicker(
                            stores: list,
                            value: store,
                            onChanged: (s) => setState(() => _storeId = s.id),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _OpenTills(store: store),
                    const SizedBox(height: 24),
                    Text('History', style: AppText.label.copyWith(color: palette.text2)),
                    const SizedBox(height: 8),
                    ShiftHistoryPanel(
                      // Keyed by store: switching shops reloads it.
                      key: ValueKey(store.id),
                      storeId: store.id,
                      currency: store.currency,
                      closedOnly: true,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _StorePicker extends StatelessWidget {
  const _StorePicker({required this.stores, required this.value, required this.onChanged});

  final List<Store> stores;
  final Store value;
  final ValueChanged<Store> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(999),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value.id,
          dropdownColor: palette.card,
          style: AppText.bodyStrong.copyWith(color: palette.text),
          items: [
            for (final s in stores) DropdownMenuItem(value: s.id, child: Text(s.name)),
          ],
          onChanged: (id) => onChanged(stores.firstWhere((s) => s.id == id)),
        ),
      ),
    );
  }
}

/// The tills open at this shop right now, oldest first. One open past
/// [hangingAfter] is flagged; a superuser can end it from here.
class _OpenTills extends ConsumerWidget {
  const _OpenTills({required this.store});

  final Store store;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final shifts = ref.watch(storeShiftsProvider(store.id));
    final superuser = ref.watch(rolesProvider).valueOrNull?.admin?.isSuperuser ?? false;

    return Container(
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(16),
      ),
      child: shifts.when(
        loading: () => const Padding(padding: EdgeInsets.all(24), child: Loading(size: 26)),
        error: (e, _) => Padding(
          padding: const EdgeInsets.all(16),
          child: ErrorState(
            error: e is ApiException ? e.displayMessage : '$e',
            onRetry: () => ref.invalidate(storeShiftsProvider(store.id)),
          ),
        ),
        data: (all) {
          final open = [for (final s in all) if (s.isOpen) s]
            ..sort((a, b) => a.openedAt.compareTo(b.openedAt));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: open.isEmpty ? palette.divider : AppColors.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('Open now', style: AppText.bodyStrong.copyWith(color: palette.text)),
                    const Spacer(),
                    Text('${open.length}', style: AppText.label.copyWith(color: palette.text2)),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.divider),
              if (open.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'No till open. Every shift here has been cashed up.',
                    style: AppText.label.copyWith(color: palette.text2),
                  ),
                )
              else
                for (final shift in open)
                  _OpenTill(
                    shift: shift,
                    currency: store.currency,
                    canForceClose: superuser,
                    onClosed: () => ref.invalidate(storeShiftsProvider(store.id)),
                  ),
            ],
          );
        },
      ),
    );
  }
}

class _OpenTill extends ConsumerWidget {
  const _OpenTill({
    required this.shift,
    required this.currency,
    required this.canForceClose,
    required this.onClosed,
  });

  final Shift shift;
  final String currency;
  final bool canForceClose;
  final VoidCallback onClosed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final length = shift.length;
    final hanging = length >= hangingAfter;
    final name = shift.cashierName ?? 'Unnamed';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: AppText.bodyStrong.copyWith(color: palette.text)),
                    Text(
                      'Since ${_clock(shift.openedAt)}',
                      style: AppText.label.copyWith(color: palette.text2),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: (hanging ? AppColors.error : AppColors.primary).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  _duration(length),
                  style: AppText.micro.copyWith(
                    color: hanging ? AppColors.error : palette.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _Figure(label: 'Float', value: formatMoney(shift.openingFloatCents, currency))),
              const SizedBox(width: 8),
              Expanded(
                child: _Figure(
                  label: 'Taken so far',
                  value: formatMoney(shift.takings?.totalCents ?? 0, currency),
                ),
              ),
            ],
          ),
          if (hanging) ...[
            const SizedBox(height: 8),
            Text(
              'Open over 12 hours. Probably never cashed up.',
              style: AppText.label.copyWith(color: AppColors.error),
            ),
          ],
          if (canForceClose) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                label: 'Force close',
                destructive: true,
                onPressed: () async {
                  final closed = await _forceClose(context, ref, shift);
                  if (closed) onClosed();
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _clock(DateTime at) {
    final l = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final today = DateTime.now();
    final sameDay = l.year == today.year && l.month == today.month && l.day == today.day;
    final time = '${two(l.hour)}:${two(l.minute)}';
    return sameDay ? time : '${two(l.day)}/${two(l.month)} $time';
  }

  static String _duration(Duration d) {
    if (d.inMinutes < 60) return '${d.inMinutes}m';
    if (d.inHours < 48) return '${d.inHours}h ${d.inMinutes % 60}m';
    return '${d.inDays}d ${d.inHours % 24}h';
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: palette.bg2,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.micro.copyWith(color: palette.text2)),
          Text(value, style: AppText.bodyStrong.copyWith(color: palette.text)),
        ],
      ),
    );
  }
}

/// Asks why, then ends the till without a count. True when it closed.
Future<bool> _forceClose(BuildContext context, WidgetRef ref, Shift shift) async {
  final reason = await showDialog<String>(
    context: context,
    builder: (_) => _ForceCloseDialog(name: shift.cashierName ?? 'this cashier'),
  );
  if (reason == null || !context.mounted) return false;
  try {
    await ref.read(backendProvider).forceCloseShift(shift.id, notes: reason);
    if (context.mounted) showToast(context, 'Till closed. No cash was counted.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showToast(context, e.displayMessage, isError: true);
    // Somebody cashed up in the meantime: the list is stale either way.
    return e.isConflict;
  }
}

/// Owns its controller, for the reason admin_confirm.dart's dialog does.
class _ForceCloseDialog extends StatefulWidget {
  const _ForceCloseDialog({required this.name});

  final String name;

  @override
  State<_ForceCloseDialog> createState() => _ForceCloseDialogState();
}

class _ForceCloseDialogState extends State<_ForceCloseDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    final why = _reason.text.trim();
    if (why.isEmpty) return;
    Navigator.of(context).pop(why);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return AlertDialog(
      backgroundColor: palette.card,
      title: Text('Force close this till?', style: AppText.bodyStrong.copyWith(color: palette.text)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'This ends ${widget.name}\'s shift without counting the drawer, and '
            'records you as the one who closed it.',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 12),
          AppInput(
            controller: _reason,
            placeholder: 'Why (e.g. forgot to cash up)',
            fill: palette.bg2,
            autofocus: true,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: AppText.label.copyWith(color: palette.text2)),
        ),
        AppButton(label: 'Force close', destructive: true, onPressed: _submit),
      ],
    );
  }
}
