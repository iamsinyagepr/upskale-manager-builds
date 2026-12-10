import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../core/theme/theme_controller.dart';
import '../../core/updates/update_banner.dart';
import '../../models/roles.dart';
import '../../widgets/app_button.dart';
import '../../widgets/info_note.dart';
import '../../widgets/page_body.dart';
import '../../widgets/states.dart';
import 'delete_account.dart';
import '../auth/auth_controller.dart';
import '../notifications/push_controller.dart';
import '../orders/order_alert.dart';
import '../shell/app_mode.dart';
import '../shift/cashout_sheet.dart';
import '../shift/shift_controller.dart';

/// Who is signed in, which store this session is working on, and the way out.
///
/// The store picker lives here rather than as a gate on launch: **a user may
/// staff several stores** — the `store_staff` primary key is the (store, user)
/// pair — but almost nobody does, and making everyone answer a question that
/// has one answer for most of them is a screen for the schema's benefit.
class AccountScreen extends ConsumerWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    // final config = ref.watch(appConfigProvider);
    final rolesAsync = ref.watch(rolesProvider);
    final active = ref.watch(activeStoreProvider);

    return rolesAsync.when(
      loading: () => const Loading(),
      error: (error, _) => ErrorState(
        error: error,
        onRetry: () => ref.invalidate(rolesProvider),
      ),
      data: (roles) {
        // Coordinator memberships are not bindable: the coordinator screens
        // read every coordinated shop at once and never consult the binding.
        final bindable = [
          for (final s in roles.stores)
            if (!s.isCoordinator) s,
        ];
        final canSwitchStores = roles.isAdmin || roles.isCoordinator;

        return PageBody(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: ListView(
            children: [
              // No "Account" heading: the rail's highlighted icon already says so,
              // and the first card names the person, which is more use.
              _Card(
                title: 'Signed in',
                children: [
                  _Line(label: roles.user.label),
                  _Line(
                    label: [
                      if (roles.isAdmin) 'Admin (${roles.admin!.level})',
                      if (roles.isStaff)
                        '${roles.stores.length} store'
                            '${roles.stores.length == 1 ? '' : 's'}',
                      if (roles.isDriver) 'Driver',
                    ].join(' · '),
                    muted: true,
                  ),
                ],
              ),
              // What this device is being used as, and — where the shop hands a
              // till between people — whose shift is on it.
              _ShiftCard(roles: roles),

              // **Only the shops a binding means something for.**
              //
              // This picks which shop the app is bound to - whose queue the
              // Orders tab opens, whose till the Sell tab rings up. A coordinator
              // has no use for it: their screens read every shop they coordinate
              // at once and never look at the binding, so offering it asked them
              // to choose between things that were all already on screen, and
              // choosing changed nothing they could see.
              //
              // Somebody who staffs one till and coordinates two others still
              // gets it, holding only the till - which is the one shop the
              // binding governs for them.
              if (bindable.isNotEmpty)
                _Card(
                  title: 'Store',
                  children: [
                    // Only an admin or coordinator account may switch which
                    // store this device is bound to — a plain staff account
                    // works exactly one, however many it is technically
                    // listed against. See activeStoreProvider.
                    if (canSwitchStores && bindable.length > 1)
                      // A dropdown rather than a stack of rows: this is one
                      // choice with one current answer, and a shop chain
                      // with eight locations turned it into most of the
                      // screen.
                      _StoreDropdown(
                        stores: bindable,
                        active: active?.storeId,
                        onSelect: (id) =>
                            ref.read(appConfigProvider.notifier).setStore(id),
                      )
                    else
                      _Line(label: (active ?? bindable.first).name),
                    if (canSwitchStores &&
                        bindable.length > 1 &&
                        active == null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Pick one to open its queue.',
                        style: AppText.label.copyWith(color: palette.text2),
                      ),
                    ],
                  ],
                ),
              const _AlertCard(),
              AppVersionCard(
                isAdmin: roles.isAdmin,
                card: (title, children) =>
                    _Card(title: title, children: children),
              ),

              const SizedBox(height: 10),
              // **Light, dark, or follow the device**, and remembered.
              //
              // On the account screen rather than in an app bar: a till's theme is
              // set once by whoever sets the shop up, not toggled during service,
              // and a button in every header would be a permanent invitation to
              // fiddle with something nobody needs to change twice.
              Builder(
                builder: (context) {
                  final mode = ref.watch(themeControllerProvider);
                  return AppButton(
                    label: 'Theme: ${mode.label}',
                    icon: mode.icon,
                    color: AppColors.secondary,
                    expand: true,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    onPressed: () {
                      final controller = ref.read(
                        themeControllerProvider.notifier,
                      );
                      controller.set(controller.next);
                    },
                  );
                },
              ),
              // **Only when there is something to restore.** A control that
              // undoes a thing nobody has done is a question with no answer, and
              // this screen has enough buttons on it already.
              Builder(
                builder: (context) {
                  final hidden = ref.watch(dismissedNotesProvider);
                  if (hidden.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: AppButton(
                      label: 'Show hidden notes (${hidden.length})',
                      icon: Icons.visibility_outlined,
                      color: AppColors.secondary,
                      expand: true,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      onPressed: () => ref
                          .read(dismissedNotesProvider.notifier)
                          .restoreAll(),
                    ),
                  );
                },
              ),
              // **Not while somebody has the till.**
              //
              // Signing out with a shift open abandons a drawer: the cash is
              // counted in, the sales are attributed, and nobody has said what
              // was in it at the end. The shift stays open on the server, so the
              // next person to arrive is told the till is taken by somebody who
              // has gone home - and the only way out of that is a cash-up
              // nobody is there to do.
              //
              // The way off a till is the cash-up above, which ends the shift
              // AND the session. This button is for a device that is not holding
              // one.
              if (!_holdsAnOpenTill(ref, roles)) const SizedBox(height: 10),
              if (!_holdsAnOpenTill(ref, roles))
                AppButton(
                  label: 'Sign out',
                  icon: Icons.logout,
                  destructive: true,
                  expand: true,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  onPressed: () async {
                    // Before the sign-out, while the credential still works: the
                    // DELETE needs it. A shared till that keeps its registration
                    // goes on ringing for the shop the last person was staffing.
                    await ref.read(pushControllerProvider).stop();
                    await ref.read(authControllerProvider.notifier).signOut();
                    // **Back to the setup question, not to a password box.**
                    //
                    // Signing out of a personal device is handing it back, and
                    // the next person to pick it up may not be the same kind
                    // of user at all - a manager's tablet becomes the till
                    // when the shop buys a second one. Dropping it on an email
                    // screen assumes the answer to a question nobody has asked
                    // yet.
                    //
                    // Clears the store binding with it: that belonged to
                    // whoever was signed in, and leaving it would hand the
                    // next person a device already pointed at somebody else's
                    // shop.
                    await ref
                        .read(appConfigProvider.notifier)
                        .clearDeviceRole();
                    ref.invalidate(rolesProvider);
                  },
                ),
              const SizedBox(height: 6),
              DeleteAccountButton(
                businessRole: roles.isAdmin || roles.stores.isNotEmpty,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// How loudly a new order announces itself.
///
/// The on/off switch is on the queue's header bar, where the person who wants
/// it silenced is already standing. *How many times it rings* is not that kind
/// of decision — it is set once for the shop and then left alone — so it lives
/// here, and the two controls share one stored value.
class _AlertCard extends ConsumerStatefulWidget {
  const _AlertCard();

  @override
  ConsumerState<_AlertCard> createState() => _AlertCardState();
}

class _AlertCardState extends ConsumerState<_AlertCard> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final alert = ref.watch(orderAlertProvider);
    final registered = ref.watch(pushControllerProvider).isRegistered;

    return _Card(
      title: 'New order alert',
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                alert.enabled ? 'Sound on' : 'Sound off',
                style: AppText.body.copyWith(color: palette.text),
              ),
            ),
            Switch(
              value: alert.enabled,
              activeThumbColor: AppColors.primary,
              onChanged: (v) async {
                await alert.setEnabled(v);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
        // Whether this device can be reached with the app CLOSED, which the
        // sound setting above says nothing about.
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 6),
          child: Row(
            children: [
              Icon(
                registered
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_off_outlined,
                size: 15,
                color: registered ? AppColors.primary : palette.text2,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  registered
                      ? 'This device is reachable when the app is closed.'
                      : 'Not reachable when the app is closed. Allow '
                            'notifications, or sign in again.',
                  style: AppText.micro.copyWith(color: palette.text2),
                ),
              ),
            ],
          ),
        ),
        if (alert.enabled) ...[
          const SizedBox(height: 4),
          Text(
            'Rings this many times, then stops on its own.',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final count in OrderAlert.repeatOptions)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _RepeatChip(
                    count: count,
                    selected: alert.repeats == count,
                    onTap: () async {
                      await alert.setRepeats(count);
                      if (!mounted) return;
                      setState(() {});
                      // Play it at the new length. Choosing "10" without
                      // hearing what ten sounds like is choosing blind.
                      await alert.ring();
                    },
                  ),
                ),
              const Spacer(),
              IconButton(
                tooltip: 'Stop',
                onPressed: alert.stop,
                icon: Icon(Icons.stop_circle_outlined, color: palette.text2),
              ),
            ],
          ),
        ],

        // **Outside the switch, deliberately.**
        //
        // How many times it rings only means something once it rings at all,
        // so that stays above. Which sound it makes does not: somebody
        // choosing a tone for tomorrow, or telling two shops next door apart,
        // is doing it on a quiet till with the alert off — and hiding the
        // picker behind the switch made the setting look like it did not
        // exist. Picking one plays it, whether or not the alert is on.
        const SizedBox(height: 14),
        Text('Sound', style: AppText.label.copyWith(color: palette.text2)),
        const SizedBox(height: 2),
        Text(
          // What somebody is actually choosing on. Two shops next door to
          // each other both hearing "Chime" is the problem this solves.
          'Picking one plays it.',
          style: AppText.micro.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 6),
        // **A dropdown, not five stacked cards.**
        //
        // Five tones at 60-odd points each spent a third of this screen on a
        // setting chosen once and never again, and pushed the alert switch -
        // which is checked every shift - off the top of a phone. A dropdown
        // shows the current answer in one row and the others only when asked.
        //
        // Picking still plays it, which is the whole point: the choice is being
        // made by ear.
        _ToneDropdown(
          tone: alert.tone,
          onSelect: (tone) async {
            await alert.setTone(tone);
            if (!mounted) return;
            setState(() {});
            await alert.ring();
          },
        ),
      ],
    );
  }
}

/// Which sound, in one row.
///
/// The room each tone suits rides along under its name in the open list - that
/// is what somebody is choosing on, and "Knock" alone does not say which of two
/// shops next door is ringing.
class _ToneDropdown extends StatelessWidget {
  const _ToneDropdown({required this.tone, required this.onSelect});

  final AlertTone tone;
  final ValueChanged<AlertTone> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<AlertTone>(
          value: tone,
          isExpanded: true,
          borderRadius: BorderRadius.circular(12),
          dropdownColor: palette.card,
          icon: Icon(Icons.expand_more, color: palette.text2),
          // The closed row is the name alone: the detail is there to CHOOSE by
          // and reads as clutter once the choice is made.
          selectedItemBuilder: (context) => [
            for (final t in AlertTone.values)
              Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    const Icon(Icons.volume_up, size: 18),
                    const SizedBox(width: 10),
                    Text(
                      t.label,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                  ],
                ),
              ),
          ],
          items: [
            for (final t in AlertTone.values)
              DropdownMenuItem(
                value: t,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      t.label,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    Text(
                      t.detail,
                      style: AppText.micro.copyWith(color: palette.text2),
                    ),
                  ],
                ),
              ),
          ],
          onChanged: (t) {
            if (t != null) onSelect(t);
          },
        ),
      ),
    );
  }
}

class _RepeatChip extends StatelessWidget {
  const _RepeatChip({
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(100),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : palette.bg,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Text(
          '$count',
          style: AppText.labelStrong.copyWith(
            color: selected ? AppColors.inkOn(AppColors.primary) : palette.text,
          ),
        ),
      ),
    );
  }
}

/// Which shop this device is bound to.
///
/// One choice with one current answer, so a dropdown rather than a column of
/// tiles - a chain with eight locations turned that column into most of the
/// screen, for a setting touched once when the tablet is set up.
class _StoreDropdown extends StatelessWidget {
  const _StoreDropdown({
    required this.stores,
    required this.active,
    required this.onSelect,
  });

  final List<StaffMembership> stores;
  final String? active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          // Null until somebody picks, which is what renders the hint below
          // rather than silently binding whichever shop sorted first.
          value: active,
          isExpanded: true,
          hint: Text(
            'Choose a store',
            style: AppText.body.copyWith(color: palette.text2),
          ),
          borderRadius: BorderRadius.circular(10),
          dropdownColor: palette.card,
          icon: Icon(Icons.expand_more, color: palette.text2),
          items: [
            for (final store in stores)
              DropdownMenuItem(
                value: store.storeId,
                child: Text(
                  store.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
              ),
          ],
          onChanged: (id) {
            if (id != null) onSelect(id);
          },
        ),
      ),
    );
  }
}

/// This device's mode, its shift, and the way out of both.
///
/// All three belong together because they answer one question: who is this
/// device, right now. The mode decides the rail, the handover switch decides
/// whether the till waits for a code, and the cash-up ends the shift that the
/// code started.
/// Whether this device is holding a till somebody has not cashed up.
///
/// **Only on a device that unlocks with a code.** A manager's phone signing
/// out does not abandon a drawer - they never took one - and blocking them
/// would be blocking the wrong person. A counter or a kitchen screen IS the
/// device the shift lives on.
bool _holdsAnOpenTill(WidgetRef ref, Roles roles) {
  final role = ref.watch(appConfigProvider).deviceRole;
  if (role == null || !role.usesAccessCode) return false;

  final store = ref.watch(activeStoreProvider);
  if (store == null) return false;

  final shift = ref.watch(shiftControllerProvider(store.storeId));
  return shift.current != null;
}

class _ShiftCard extends ConsumerWidget {
  const _ShiftCard({required this.roles});

  final Roles roles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final mode = deviceMode(ref, roles);
    final store = ref.watch(activeStoreProvider);
    // A till knows what it is, so there is nothing here to change - and the
    // stored choice this would clear is not what the gate reads anyway.
    final fixed = ref.watch(appConfigProvider).deviceRole?.impliedMode != null;

    final available = [
      for (final m in AppMode.values)
        if (m.availableTo(roles)) m,
    ];

    return _Card(
      title: 'This device',
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                mode?.label ?? 'Not set',
                style: AppText.body.copyWith(color: palette.text),
              ),
            ),
            // Nothing to change between when there is only one thing to be.
            if (available.length > 1 && !fixed)
              TextButton(
                onPressed: () => ref.read(appModeProvider.notifier).clear(),
                child: Text(
                  'Change',
                  style: AppText.label.copyWith(color: AppColors.primary),
                ),
              ),
          ],
        ),

        // **Outside the mode, deliberately.** Who is on the till is a fact
        // about the shop rather than about the surface in front of you, and
        // the two people who may end a shift are the cashier who opened it and
        // an administrator — the second of whom is usually holding a manager's
        // device, in a different mode entirely. Keeping this behind
        // `mode == staff` hid the cash-up from the one person who could still
        // reach a till whose cashier had gone home.
        if (store != null) _ShiftStatus(storeId: store.storeId, roles: roles),
      ],
    );
  }
}

/// Who is on the till, and the way to end their shift.
/// Who has the till, and the way off it.
///
/// The cash-up is the **only** way a shift ends: nothing expires one, and a
/// session that dies at the reset hour leaves the shift standing. So this
/// button is not a convenience — without it somewhere reachable, a till whose
/// cashier has knocked off tells the next person the shop is taken and offers
/// them nothing to do about it.
class _ShiftStatus extends ConsumerWidget {
  const _ShiftStatus({required this.storeId, required this.roles});

  final String storeId;
  final Roles roles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final shift = ref.watch(shiftControllerProvider(storeId));
    final current = shift.current;

    if (shift.loading || current == null) return const SizedBox.shrink();

    final onTheTill =
        ref.watch(appConfigProvider).deviceRole == DeviceRole.counter;
    final since = TimeOfDay.fromDateTime(current.openedAt);

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // const SizedBox(height: 12),
          // Text(
          //   'On the till',
          //   style: AppText.label.copyWith(color: palette.text2),
          // ),
          const SizedBox(height: 2),
          Container(height: 1, color: palette.bg2),
          const SizedBox(height: 7),
          Text(
            '${current.cashierName} · since '
            '${since.hour.toString().padLeft(2, '0')}:'
            '${since.minute.toString().padLeft(2, '0')}',
            style: AppText.body.copyWith(color: palette.text),
          ),
          const SizedBox(height: 10),

          // **Who this is offered to.** The server lets the cashier who opened
          // a shift close it, and an administrator; a button that always 403s
          // teaches people to ignore the screen.
          //
          // `isMine` alone is not enough to recognise the cashier: it is held
          // in memory from the moment this device opened the shift, so a till
          // that restarted mid-shift would lose the way off itself. A counter
          // IS the till, and its keypad refuses a second person while a shift
          // is open — so whoever is signed in on one opened it.
          if (shift.isMine || onTheTill || roles.isAdmin)
            AppButton(
              label: 'Cash up and hand over',
              icon: Icons.logout,
              color: AppColors.secondary,
              expand: true,
              padding: const EdgeInsets.symmetric(vertical: 12),
              onPressed: () =>
                  showCashout(context, ref, storeId: storeId, currency: 'ZAR'),
            )
          else
            Text(
              'Only ${current.cashierName} or an administrator can cash this '
              'shift up.',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: AppText.label.copyWith(color: palette.text2)),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, this.muted = false});

  final String label;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(
        label,
        style: (muted ? AppText.label : AppText.body).copyWith(
          color: muted ? palette.text2 : palette.text,
        ),
      ),
    );
  }
}
