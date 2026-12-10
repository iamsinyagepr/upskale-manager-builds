import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../models/roles.dart';
import '../../widgets/confirm.dart';
import '../../widgets/states.dart';
import '../../widgets/pane_fab.dart';
import 'admin_controller.dart';
import 'new_staff_dialog.dart';

/// Everybody who staffs anything, and where.
///
/// **People, not memberships.** The per-store staff list already answers "who
/// works here"; the question it cannot answer is the one an operator actually
/// has - "where does this person already work, and where should they also work"
/// - which otherwise meant opening every store in turn and remembering what was
/// in each.
///
/// It is also what makes a coordinator practical: that role is three or five
/// grants to one person, and doing them from five different screens is how one
/// gets forgotten.
class StaffPane extends ConsumerStatefulWidget {
  const StaffPane({required this.state, super.key});

  final AdminState state;

  @override
  ConsumerState<StaffPane> createState() => _StaffPaneState();
}

class _StaffPaneState extends ConsumerState<StaffPane> {
  List<StaffPerson>? _people;
  Object? _error;
  bool _busy = false;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final people = await ref.read(backendProvider).allStaff();
      if (!mounted) return;
      setState(() {
        _people = people;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    if (_error != null) return ErrorState(error: _error!, onRetry: _load);

    final people = _people;
    if (people == null) return const Loading();

    if (people.isEmpty) {
      // The button comes too, or the one screen with nobody on it is the one
      // screen with no way to add anybody.
      return Stack(
        children: [
          const EmptyState(
            title: 'Nobody on staff yet',
            detail:
                'Add somebody and they will appear here with every shop they '
                'work at.',
          ),
          if (!_busy)
            PaneFab(
              label: 'Add staff',
              icon: Icons.person_add_alt,
              onPressed: _addNewPerson,
            ),
        ],
      );
    }

    final needle = _search.trim().toLowerCase();
    final visible = needle.isEmpty
        ? people
        : [
            for (final p in people)
              if (p.label.toLowerCase().contains(needle) ||
                  (p.email ?? '').toLowerCase().contains(needle) ||
                  p.posts.any(
                    (s) => s.storeName.toLowerCase().contains(needle),
                  ))
                p,
          ];

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              onChanged: (v) => setState(() => _search = v),
              decoration: InputDecoration(
                hintText: 'Find a person or a store',
                prefixIcon: const Icon(Icons.search, size: 20),
                isDense: true,
                filled: true,
                fillColor: palette.bg2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: visible.isEmpty
                  ? const EmptyState(title: 'Nobody matches that')
                  : ListView.separated(
                      padding: EdgeInsets.only(
                        bottom: PaneFab.scrollInset(context),
                      ),
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, i) => _PersonRow(
                        person: visible[i],
                        busy: _busy,
                        onAdd: () => _addToStore(visible[i]),
                      ),
                    ),
            ),
          ],
        ),
        // **Somebody who has never worked anywhere.** Every row here adds an
        // EXISTING person to another shop; a brand new cashier has no row to
        // press, and sending an operator into a store editor to make one is
        // the walk this screen exists to remove.
        if (!_busy)
          PaneFab(
            label: 'Add staff',
            icon: Icons.person_add_alt,
            onPressed: _addNewPerson,
          ),
      ],
    );
  }

  /// Creates an account and puts it on a shop, in one pass.
  ///
  /// The store comes first: a staff member with no posting is a row nothing can
  /// act on, and asking "who" before "where" would let one be created.
  Future<void> _addNewPerson() async {
    final stores = widget.state.stores;
    if (stores.isEmpty) {
      _say('Onboard a store first - staff are added to one.');
      return;
    }

    final store = await showDialog<Store>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Add somebody to'),
        children: [
          for (final store in stores)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(store),
              child: Text(store.name),
            ),
        ],
      ),
    );
    if (store == null || !mounted) return;

    // The same dialog the store editor uses, so the two cannot ask for
    // different things or validate an address differently.
    final entry = await showDialog<NewStaff>(
      context: context,
      builder: (_) => const NewStaffDialog(),
    );
    if (entry == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref
          .read(adminControllerProvider.notifier)
          .grantStaff(
            store.id,
            email: entry.email,
            role: entry.role,
            password: entry.password,
            name: entry.name,
          );
      await _load();
      _say('${entry.name} now works at ${store.name}.');
    } on ApiException catch (e) {
      _say(e.displayMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Puts this person on another shop, in a chosen role.
  ///
  /// Goes through the same store-scoped grant the store screen uses - this
  /// screen removes the walk between stores, not the rule about who may do it.
  Future<void> _addToStore(StaffPerson person) async {
    final email = person.email;
    if (email == null || email.isEmpty) {
      _say('That account has no email address, so it cannot be granted here.');
      return;
    }

    if (widget.state.stores.every((s) => person.worksAt(s.id))) {
      _say('${person.label} already works at every store.');
      return;
    }

    // **Every shop, with the ones they already work at marked.**
    //
    // Listing only the shops they are NOT on hid the answer to the question
    // somebody is actually asking - where does this person already work - and
    // left them counting the list against their memory. The marked ones are
    // shown and cannot be picked, which says why.
    final store = await showDialog<Store>(
      context: context,
      builder: (context) {
        final palette = AppPalette.of(context);
        return SimpleDialog(
          title: Text('Add ${person.label} to'),
          children: [
            for (final store in widget.state.stores)
              SimpleDialogOption(
                onPressed: person.worksAt(store.id)
                    ? null
                    : () => Navigator.of(context).pop(store),
                child: Row(
                  children: [
                    Icon(
                      person.worksAt(store.id)
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 18,
                      color: person.worksAt(store.id)
                          ? AppColors.primary
                          : palette.text2,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        store.name,
                        style: TextStyle(
                          color: person.worksAt(store.id)
                              ? palette.text2
                              : palette.text,
                        ),
                      ),
                    ),
                    if (person.worksAt(store.id))
                      Text(
                        person.posts
                            .firstWhere((p) => p.storeId == store.id)
                            .role,
                        style: AppText.micro.copyWith(color: palette.text2),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
    if (store == null || !mounted) return;

    final role = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('As what, at ${store.name}?'),
        children: [
          for (final option in const [
            (value: 'staff', detail: 'Works the till and the queue.'),
            (value: 'owner', detail: 'Also edits the menu and the shop.'),
            (
              value: 'coordinator',
              detail: 'Works the queue only - no till, no cash-up.',
            ),
            (
              value: 'kitchen',
              detail: 'The ticket board only - no till, no menu, no money.',
            ),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(option.value),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(option.value),
                subtitle: Text(option.detail),
              ),
            ),
        ],
      ),
    );
    if (role == null || !mounted) return;

    final ok = await confirmAction(
      context,
      title: 'Add ${person.label} to ${store.name}?',
      detail: 'They will be able to act on that shop as $role.',
      confirmLabel: 'Add',
      destructive: false,
    );
    if (!ok || !mounted) return;

    setState(() => _busy = true);
    try {
      // No password: this account exists, so the grant is a membership rather
      // than an invitation.
      await ref
          .read(adminControllerProvider.notifier)
          .grantStaff(store.id, email: email, role: role);
      await _load();
      _say('${person.label} now works at ${store.name}.');
    } on ApiException catch (e) {
      _say(e.displayMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

/// One person, and every shop they work at.
class _PersonRow extends StatelessWidget {
  const _PersonRow({
    required this.person,
    required this.busy,
    required this.onAdd,
  });

  final StaffPerson person;
  final bool busy;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      person.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    if (person.email != null)
                      Text(
                        person.email!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.micro.copyWith(color: palette.text2),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Add to another store',
                onPressed: busy ? null : onAdd,
                icon: const Icon(
                  Icons.add_business_outlined,
                  size: 20,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final post in person.posts)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: palette.bg2,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    // The role beside the shop, because the same person can be
                    // an owner in one and coordinate another - and which is
                    // which decides what they can do there.
                    '${post.storeName} · ${post.role}',
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
