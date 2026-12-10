import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/terminal.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/confirm.dart';
import '../../widgets/states.dart';
import '../../widgets/app_overlays.dart';

/// Which card machine this shop has.
///
/// Recorded now so that the day a terminal arrives, the till already knows what
/// it is talking to. Until then it does one useful thing on its own: it tells
/// the shop plainly whether the machine they have **can** be driven, which is a
/// question they otherwise answer by trying.
///
/// **The API key is write-only.** The server never returns it and this screen
/// never shows it — a key that can move money has no business sitting in a
/// text field on a tablet left on a counter. All that comes back is whether one
/// is saved.
class TerminalPanel extends ConsumerStatefulWidget {
  const TerminalPanel({super.key, required this.storeId});

  final String storeId;

  @override
  ConsumerState<TerminalPanel> createState() => _TerminalPanelState();
}

class _TerminalPanelState extends ConsumerState<TerminalPanel> {
  List<PaymentTerminal>? _terminals;
  String? _error;
  bool _busy = false;

  /// Which one is being edited, or null for the "add" form.
  PaymentTerminal? _editing;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await ref.read(backendProvider).terminals(widget.storeId);
      if (mounted) setState(() => _terminals = list);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final terminals = _terminals;

    if (terminals == null && _error == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Loading(size: 26),
      );
    }

    // **The form is a modal, not a replacement for the list.**
    //
    // It used to swap itself in where the panel stood, inside the Payments tab
    // of a store editor that already has its own tab row, back button and save
    // bar. Adding a card machine then looked like editing the shop, three
    // chrome bars deep, and cancelling dropped you back into a tab you had to
    // work out you were still in. AppModal is an OverlayPortal, so it renders
    // above the whole app from here without needing a Stack.
    if (_adding || _editing != null) {
      return Stack(
        children: [
          _list(context, palette, terminals),
          AppModal(
            open: true,
            onDismiss: () => setState(() {
              _adding = false;
              _editing = null;
            }),
            child: _TerminalForm(
              key: ValueKey(_editing?.id ?? 'new'),
              existing: _editing,
              busy: _busy,
              onCancel: () => setState(() {
                _adding = false;
                _editing = null;
              }),
              onSave: _save,
            ),
          ),
        ],
      );
    }

    return _list(context, palette, terminals);
  }

  Widget _list(
    BuildContext context,
    AppPalette palette,
    List<PaymentTerminal>? terminals,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null)
          Text(_error!, style: AppText.label.copyWith(color: AppColors.error))
        else if (terminals!.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'No card machine recorded. The cashier reads the total off the '
              'screen and types it in, which is one transposed digit away '
              'from charging the wrong amount.',
              style: AppText.label.copyWith(color: palette.text2),
            ),
          )
        else
          for (final t in terminals)
            _TerminalRow(
              terminal: t,
              busy: _busy,
              onEdit: () => setState(() => _editing = t),
              onDelete: () => _delete(t),
            ),

        const SizedBox(height: 12),
        AppButton(
          label: 'Add a card machine',
          icon: Icons.add,
          color: AppColors.secondary,
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 13),
          onPressed: _busy ? null : () => setState(() => _adding = true),
        ),
      ],
    );
  }

  Future<void> _save(Map<String, dynamic> body) async {
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final backend = ref.read(backendProvider);
      if (_editing != null) {
        await backend.updateTerminal(_editing!.id, body);
      } else {
        await backend.createTerminal(widget.storeId, body);
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _adding = false;
        _editing = null;
      });
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.isValidation
            ? e.fields.entries.map((f) => '${f.key} ${f.value}').join(', ')
            : e.displayMessage;
      });
    }
  }

  Future<void> _delete(PaymentTerminal t) async {
    final go = await confirmAction(
      context,
      title: 'Remove ${t.label.isEmpty ? t.provider.label : t.label}?',
      detail:
          'The till stops knowing about this machine, and any saved key '
          'goes with it. Payments already taken are unaffected.',
      confirmLabel: 'Remove',
    );
    if (!go) return;

    setState(() => _busy = true);
    try {
      await ref.read(backendProvider).deleteTerminal(t.id);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }
}

class _TerminalRow extends StatelessWidget {
  const _TerminalRow({
    required this.terminal,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
  });

  final PaymentTerminal terminal;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final blocked = terminal.blockedBecause;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              // Green when the till could actually send it an amount today.
              terminal.isDrivable && blocked == null
                  ? Icons.tap_and_play
                  : Icons.keyboard_outlined,
              size: 20,
              color: terminal.isDrivable && blocked == null
                  ? AppColors.primary
                  : palette.text2,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    terminal.label.isEmpty
                        ? terminal.provider.label
                        : '${terminal.provider.label} · ${terminal.label}',
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                  Text(
                    [
                      terminal.connection.label,
                      if (terminal.terminalId != null) terminal.terminalId!,
                      if (terminal.hasSecret) 'key saved',
                    ].join(' · '),
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                  if (blocked != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      blocked,
                      style: AppText.micro.copyWith(color: palette.text2),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              tooltip: 'Edit',
              onPressed: busy ? null : onEdit,
              icon: Icon(Icons.tune, size: 20, color: palette.text2),
            ),
            IconButton(
              tooltip: 'Remove',
              onPressed: busy ? null : onDelete,
              icon: const Icon(Icons.close, size: 18, color: AppColors.error),
            ),
          ],
        ),
      ),
    );
  }
}

/// Picking the make, then whatever that make needs.
class _TerminalForm extends StatefulWidget {
  const _TerminalForm({
    super.key,
    required this.existing,
    required this.busy,
    required this.onCancel,
    required this.onSave,
  });

  final PaymentTerminal? existing;
  final bool busy;
  final VoidCallback onCancel;
  final Future<void> Function(Map<String, dynamic> body) onSave;

  @override
  State<_TerminalForm> createState() => _TerminalFormState();
}

class _TerminalFormState extends State<_TerminalForm> {
  late TerminalProvider _provider;
  late TerminalConnection _connection;
  late final TextEditingController _label;
  late final TextEditingController _merchant;
  late final TextEditingController _serial;
  final _secret = TextEditingController();

  @override
  void initState() {
    super.initState();
    final t = widget.existing;
    _provider = t?.provider ?? TerminalProvider.yoco;
    _connection =
        t?.connection ??
        (_provider.canBeDriven
            ? TerminalConnection.cloud
            : TerminalConnection.manual);
    _label = TextEditingController(text: t?.label ?? '');
    _merchant = TextEditingController(text: t?.merchantId ?? '');
    _serial = TextEditingController(text: t?.terminalId ?? '');
  }

  @override
  void dispose() {
    _label.dispose();
    _merchant.dispose();
    _serial.dispose();
    _secret.dispose();
    super.dispose();
  }

  /// Picking a make that cannot be driven forces the connection to manual.
  ///
  /// The server refuses the other combination, and letting somebody choose it
  /// here only to have it bounce back as a validation error would be asking a
  /// question with a wrong answer available.
  void _pick(TerminalProvider provider) {
    setState(() {
      _provider = provider;
      if (!provider.canBeDriven) {
        _connection = TerminalConnection.manual;
      } else if (_connection == TerminalConnection.manual) {
        _connection = TerminalConnection.cloud;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final t = widget.existing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Make', style: AppText.label.copyWith(color: palette.text2)),
        const SizedBox(height: 6),
        for (final provider in TerminalProvider.values)
          _Choice(
            label: provider.label,
            detail: provider.detail,
            selected: _provider == provider,
            onTap: () => _pick(provider),
          ),

        const SizedBox(height: 14),
        Text(
          'How the till reaches it',
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 6),
        for (final connection in TerminalConnection.values)
          if (_provider.canBeDriven || connection == TerminalConnection.manual)
            _Choice(
              label: connection.label,
              detail: connection.detail,
              selected: _connection == connection,
              onTap: () => setState(() => _connection = connection),
            ),

        const SizedBox(height: 14),
        _field(context, 'What you call it', _label, 'Front counter'),
        _field(context, 'Merchant ID', _merchant, 'From your provider'),
        _field(context, 'Terminal serial', _serial, 'Printed on the machine'),

        if (_connection == TerminalConnection.cloud) ...[
          _field(
            context,
            t?.hasSecret == true ? 'Replace the API key' : 'API key',
            _secret,
            t?.hasSecret == true ? 'Leave blank to keep the one saved' : '',
            obscure: true,
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              // Said plainly, because somebody is about to paste a credential.
              'Stored on the server and never sent back to this device. '
              'Nobody can read it here again — replace it if it is lost.',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ),
        ],

        Row(
          children: [
            Expanded(
              child: AppButton(
                label: 'Cancel',
                color: AppColors.secondary,
                onPressed: widget.onCancel,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: AppButton(
                label: t == null ? 'Add' : 'Save',
                loading: widget.busy,
                padding: const EdgeInsets.symmetric(vertical: 13),
                onPressed: () => widget.onSave({
                  'provider': _provider.wire,
                  'connection': _connection.wire,
                  'label': _label.text.trim(),
                  'merchant_id': _merchant.text.trim(),
                  'terminal_id': _serial.text.trim(),
                  // Omitted when blank on an edit, so an untouched field does
                  // not wipe the key that is already stored.
                  if (_secret.text.trim().isNotEmpty)
                    'api_secret': _secret.text.trim(),
                }),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _field(
    BuildContext context,
    String label,
    TextEditingController controller,
    String placeholder, {
    bool obscure = false,
  }) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.label.copyWith(color: palette.text2)),
          const SizedBox(height: 5),
          AppInput(
            controller: controller,
            placeholder: placeholder.isEmpty ? null : placeholder,
            fill: palette.bg2,
            obscure: obscure,
          ),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.detail,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? AppColors.primary : Colors.transparent,
              width: 2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
              Text(detail, style: AppText.micro.copyWith(color: palette.text2)),
            ],
          ),
        ),
      ),
    );
  }
}
