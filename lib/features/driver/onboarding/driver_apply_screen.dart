import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text.dart';
import '../../../models/driver.dart';
import '../../../widgets/app_input.dart';
import '../../auth/auth_scaffold.dart';
import '../../auth/auth_controller.dart';
import 'driver_sign_up_screen.dart';

/// A signed-in account applying to drive: who they are and what they drive.
///
/// Sends `POST /drivers/me`, which makes a pending driver record the business
/// approves or rejects in its console. The same form applies again after a
/// rejection, starting from what was sent last time ([previous]) — the
/// rejection's note usually says which field to fix.
///
/// The rules are the server's, and the same an administrator adding somebody
/// meets: a vehicle is required, and a car needs enough for a customer to
/// recognise it.
class DriverApplyScreen extends ConsumerStatefulWidget {
  const DriverApplyScreen({super.key, this.previous});

  /// The application being made again, after a rejection. Pushed over the
  /// application screen in that case, and popped once sent.
  final Driver? previous;

  @override
  ConsumerState<DriverApplyScreen> createState() => _DriverApplyScreenState();
}

class _DriverApplyScreenState extends ConsumerState<DriverApplyScreen> {
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _make;
  late final TextEditingController _model;
  late final TextEditingController _color;
  late final TextEditingController _registration;
  String? _vehicle;
  bool _loading = false;
  String? _error;

  static const _fieldPadding = EdgeInsets.symmetric(
    horizontal: 20,
    vertical: 18,
  );

  @override
  void initState() {
    super.initState();
    final previous = widget.previous;
    final draft = previous == null ? null : DriverApplication.of(previous);
    _name = TextEditingController(
      text: draft?.name ?? ref.read(driverApplicantNameProvider) ?? '',
    );
    _phone = TextEditingController(text: draft?.phone ?? '');
    _make = TextEditingController(text: draft?.vehicleMake ?? '');
    _model = TextEditingController(text: draft?.vehicleModel ?? '');
    _color = TextEditingController(text: draft?.vehicleColor ?? '');
    _registration = TextEditingController(
      text: draft?.vehicleRegistration ?? '',
    );
    final type = draft?.vehicleType;
    _vehicle = type != null && type.isNotEmpty ? type : null;
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _make, _model, _color, _registration]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final vehicle = _vehicle;
    if (vehicle == null) {
      setState(() => _error = 'Choose what you drive.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref
          .read(backendProvider)
          .applyAsDriver(
            DriverApplication(
              name: _name.text,
              phone: _phone.text,
              vehicleType: vehicle,
              vehicleRegistration: _registration.text,
              vehicleMake: vehicle == 'car' ? _make.text : null,
              vehicleModel: vehicle == 'car' ? _model.text : null,
              vehicleColor: vehicle == 'car' ? _color.text : null,
            ),
          );
      // The gate reads roles: once they say "pending", it shows the waiting
      // screen. Pushed over it to apply again, this goes back there.
      ref.invalidate(rolesProvider);
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (error is ApiException && error.error == 'already_a_driver') {
        // Approved while this form was open: nothing to apply for, and the
        // gate takes them to their deliveries once roles are read again.
        ref.invalidate(rolesProvider);
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
        return;
      }
      if (!mounted) return;
      setState(() => _error = _explain(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _explain(Object error) {
    if (error is ApiException) {
      if (error.isValidation) {
        return [
          for (final MapEntry(:key, :value) in error.fields.entries)
            '${_label(key)} $value',
        ].join('\n');
      }
      if (error.isForbidden && error.error == 'module_not_enabled') {
        return 'This business does not take drivers through this app yet.';
      }
      return error.displayMessage;
    }
    return 'Could not reach the server. Try again.';
  }

  static String _label(String field) => switch (field) {
    'name' => 'Name',
    'phone' => 'Phone',
    'vehicle_type' => 'Vehicle',
    'vehicle_make' => 'Make',
    'vehicle_model' => 'Model',
    'vehicle_color' => 'Colour',
    'vehicle_registration' => 'Registration',
    _ => field,
  };

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final business = ref.watch(
      appConfigProvider.select((c) => c.merchantName),
    );
    final again = widget.previous != null;

    return Scaffold(
      body: AuthScaffold(
        image: 'assets/configuration.png',
        buttonLabel: again ? 'Apply again' : 'Apply',
        info: again
            ? 'Fix what they asked about, then send it again.'
            : '${business ?? 'The business'} reviews this before you can '
                  'take deliveries.',
        loading: _loading,
        onCancelLoading: () => setState(() => _loading = false),
        onBack: again ? () => Navigator.of(context).pop() : null,
        error: _error,
        onSubmit: _submit,
        fields: [
          AppInput(
            controller: _name,
            placeholder: 'Full name',
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.name],
            fill: palette.bg,
            padding: _fieldPadding,
          ),
          AppInput(
            controller: _phone,
            placeholder: 'Phone',
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.telephoneNumber],
            fill: palette.bg,
            padding: _fieldPadding,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final option in DriverApplication.vehicleTypes)
                  _VehicleChip(
                    label: option.replaceAll('_', ' '),
                    selected: option == _vehicle,
                    onTap: () => setState(() => _vehicle = option),
                  ),
              ],
            ),
          ),
          if (_vehicle == 'car') ...[
            AppInput(
              controller: _make,
              placeholder: 'Make (e.g. Toyota)',
              fill: palette.bg,
              padding: _fieldPadding,
            ),
            AppInput(
              controller: _model,
              placeholder: 'Model (e.g. Corolla)',
              fill: palette.bg,
              padding: _fieldPadding,
            ),
            AppInput(
              controller: _color,
              placeholder: 'Colour',
              fill: palette.bg,
              padding: _fieldPadding,
            ),
          ],
          if (_vehicle != null && _vehicle != 'bicycle' && _vehicle != 'on_foot')
            AppInput(
              controller: _registration,
              placeholder: _vehicle == 'car'
                  ? 'Registration'
                  : 'Registration (optional)',
              textInputAction: TextInputAction.go,
              fill: palette.bg,
              padding: _fieldPadding,
              onSubmitted: (_) => _submit(),
            ),
        ],
        footer: again
            ? null
            : TextButton(
                onPressed: () =>
                    ref.read(authControllerProvider.notifier).signOut(),
                child: Text(
                  'Sign out',
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              ),
      ),
    );
  }
}

class _VehicleChip extends StatelessWidget {
  const _VehicleChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(100),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : palette.bg,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Text(
          label,
          style: AppText.micro.copyWith(
            color: selected ? AppColors.inkOn(AppColors.primary) : palette.text2,
          ),
        ),
      ),
    );
  }
}
