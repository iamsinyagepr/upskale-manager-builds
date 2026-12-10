import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/shift.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/states.dart';

/// Every handover this store has had: who worked it, when, what they took,
/// what they sold, and what moved on the shelves.
///
/// **A history, not a cash-up.** `cashout_sheet.dart` is the moment a shift
/// ends; this is the record of every one that already has, for whoever runs
/// the shop and was not standing at the counter when it happened.
class ShiftHistoryPanel extends ConsumerStatefulWidget {
  const ShiftHistoryPanel({
    super.key,
    required this.storeId,
    required this.currency,
    this.closedOnly = false,
  });

  final String storeId;
  final String currency;

  /// Only shifts that have ended: the Tills screen shows the open ones above,
  /// as hanging tills, and listing them twice would be noise.
  final bool closedOnly;

  @override
  ConsumerState<ShiftHistoryPanel> createState() => _ShiftHistoryPanelState();
}

class _ShiftHistoryPanelState extends ConsumerState<ShiftHistoryPanel> {
  List<Shift>? _shifts;
  String? _error;

  Shift? _opening;
  ShiftSummary? _detail;
  bool _detailLoading = false;
  String? _detailError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final shifts = await ref.read(backendProvider).shifts(widget.storeId);
      if (mounted) {
        setState(
          () => _shifts = widget.closedOnly
              ? [for (final s in shifts) if (!s.isOpen) s]
              : shifts,
        );
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
  }

  Future<void> _open(Shift shift) async {
    setState(() {
      _opening = shift;
      _detail = null;
      _detailError = null;
      _detailLoading = true;
    });
    try {
      final summary = await ref.read(backendProvider).shiftSummary(shift.id);
      if (!mounted) return;
      setState(() {
        _detail = summary;
        _detailLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _detailError = e.displayMessage;
        _detailLoading = false;
      });
    }
  }

  void _closeDetail() => setState(() {
    _opening = null;
    _detail = null;
    _detailError = null;
  });

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final shifts = _shifts;

    if (shifts == null && _error == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Loading(size: 26),
      );
    }
    if (_error != null) {
      return ErrorState(error: _error!, onRetry: _load);
    }
    if (shifts!.isEmpty) {
      return const EmptyState(
        title: 'No shifts yet',
        detail: 'Once somebody opens the till, every handover shows up here.',
      );
    }

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final shift in shifts) ...[
              HighlightTile(
                onTap: () => _open(shift),
                radius: 12,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            shift.cashierName ?? 'Somebody',
                            style: AppText.bodyStrong.copyWith(
                              color: palette.text,
                            ),
                          ),
                          Text(
                            shift.isOpen
                                ? 'Opened ${_stamp(shift.openedAt)} — '
                                      'still open'
                                : '${_stamp(shift.openedAt)} – '
                                      '${_stamp(shift.closedAt!)}',
                            style: AppText.label.copyWith(color: palette.text2),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      formatMoney(
                        shift.takings?.totalCents ?? 0,
                        widget.currency,
                      ),
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    const SizedBox(width: 6),
                    Icon(Icons.chevron_right, color: palette.text2, size: 20),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ],
        ),

        if (_opening != null)
          AppModal(
            open: true,
            onDismiss: _closeDetail,
            child: _detailLoading
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 30),
                    child: Loading(size: 26),
                  )
                : _detailError != null
                ? Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      _detailError!,
                      style: AppText.body.copyWith(color: AppColors.error),
                    ),
                  )
                : _ShiftDetail(
                    summary: _detail!,
                    currency: widget.currency,
                    opening: _opening!,
                  ),
          ),
      ],
    );
  }

  static String _stamp(DateTime at) {
    final l = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
  }
}

/// One shift's full handover: takings, what was sold, what moved on the
/// shelves, and the cash count — the same figures `cashout_sheet.dart` shows
/// the cashier at the moment of closing, seen here after the fact by
/// whoever runs the shop.
class _ShiftDetail extends StatelessWidget {
  const _ShiftDetail({
    required this.summary,
    required this.currency,
    required this.opening,
  });

  final ShiftSummary summary;
  final String currency;
  final Shift? opening;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final takings = summary.takings;
    final variance = summary.varianceCents;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            opening?.cashierName ?? 'Somebody',
            style: AppText.title.copyWith(color: palette.text),
          ),
          const SizedBox(height: 12),

          _row(palette, 'Orders', '${takings.orders}'),
          _row(palette, 'Sold', formatMoney(takings.totalCents, currency)),
          _row(palette, 'Cash', formatMoney(takings.cashCents, currency)),
          _row(palette, 'Card', formatMoney(takings.cardCents, currency)),
          if (takings.mobileMoneyCents > 0)
            _row(
              palette,
              'Transfer',
              formatMoney(takings.mobileMoneyCents, currency),
            ),
          if (takings.otherCents > 0)
            _row(palette, 'Other', formatMoney(takings.otherCents, currency)),
          _row(
            palette,
            'Float',
            formatMoney(summary.shift.openingFloatCents, currency),
          ),
          _row(
            palette,
            'Counted',
            formatMoney(summary.shift.countedCashCents ?? 0, currency),
          ),
          if (variance != null)
            _row(
              palette,
              variance < 0 ? 'Short' : 'Over',
              formatMoney(variance.abs(), currency),
              color: variance < 0
                  ? AppColors.error
                  : variance > 0
                  ? const Color(0xFFE0A33A)
                  : AppColors.primary,
            ),

          if (summary.items.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'Items sold',
              style: AppText.label.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 4),
            for (final item in summary.items)
              _row(
                palette,
                '${item.quantity}x ${item.name}',
                formatMoney(item.totalCents, currency),
              ),
          ],

          if (summary.stock.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'Stock used',
              style: AppText.label.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 4),
            for (final line in summary.stock)
              _row(
                palette,
                '${line.name} · ${line.reason}',
                '${line.delta} ${line.unit}',
              ),
          ],
        ],
      ),
    );
  }

  Widget _row(AppPalette palette, String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: AppText.label.copyWith(color: palette.text2),
            ),
          ),
          Text(
            value,
            style: AppText.body.copyWith(color: color ?? palette.text),
          ),
        ],
      ),
    );
  }
}
