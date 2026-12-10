import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/providers.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';

/// Standing explanatory text, in a shape that says it is not part of the work.
///
/// **The problem it solves.** These notes were grey text set directly among the
/// controls they described - the same colour as a timestamp, the same weight as
/// a label, with nothing to say where the explanation stopped and the screen
/// started. A faded brand fill and an outline make the block one object, which
/// the eye can take in or skip past as a unit.
///
/// **And then get rid of.** An explanation is worth reading once. The person
/// who has run this shop for a year does not need to be told again every
/// morning what a coordinator is, and a note with no way to close it turns from
/// help into furniture. Dismissing one hides it for good on this device.
///
/// Per device rather than per account, deliberately: the thing being remembered
/// is "somebody at this till has read this", and a shared shop tablet has one
/// answer to that regardless of who is signed in.
class InfoNote extends ConsumerWidget {
  const InfoNote(this.text, {required this.id, this.icon, super.key});

  /// What the note says. One or two sentences - anything longer is a screen
  /// that needs rethinking rather than a note that needs writing.
  final String text;

  /// Stable identifier for "this note", which is what gets remembered.
  ///
  /// **Never reuse one for different text.** Editing a note's wording keeps its
  /// id, because it is still the same explanation; writing a genuinely new one
  /// needs a new id or it arrives already dismissed for everybody who closed
  /// the old one.
  final String id;

  final IconData? icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dismissed = ref.watch(dismissedNotesProvider);
    if (dismissed.contains(id)) return const SizedBox.shrink();

    final palette = AppPalette.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        decoration: BoxDecoration(
          // Faded rather than solid: this has to read as quieter than the
          // buttons around it, and brand colour at full strength on a block of
          // text would out-shout every control on the screen.
          color: AppColors.primary.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: AppColors.primary.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon ?? Icons.info_outline,
              size: 18,
              color: AppColors.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: AppText.label.copyWith(color: palette.text),
              ),
            ),
            // Small and unlabelled. The affordance is the × everybody already
            // knows; a "Dismiss" button would give the note a call to action,
            // which is the one thing it must not have.
            IconButton(
              tooltip: 'Hide this',
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close, size: 16, color: palette.text2),
              onPressed: () =>
                  ref.read(dismissedNotesProvider.notifier).dismiss(id),
            ),
          ],
        ),
      ),
    );
  }
}

final dismissedNotesProvider =
    StateNotifierProvider<DismissedNotes, Set<String>>(
      (ref) => DismissedNotes(ref.watch(sharedPreferencesProvider)),
    );

/// Which notes this device has been told to stop showing.
///
/// One key holding a list rather than a key per note: the set is read on every
/// build of every note, and a dozen separate lookups to answer one question is
/// a worse trade than one list that is never longer than the notes in the app.
class DismissedNotes extends StateNotifier<Set<String>> {
  DismissedNotes(this._prefs) : super(_read(_prefs));

  final SharedPreferences _prefs;
  static const _key = 'onln.dismissed_notes';

  static Set<String> _read(SharedPreferences prefs) =>
      (prefs.getStringList(_key) ?? const <String>[]).toSet();

  Future<void> dismiss(String id) async {
    if (state.contains(id)) return;
    state = {...state, id};
    await _prefs.setStringList(_key, state.toList());
  }

  /// Brings every note back.
  ///
  /// For a settings screen, and for the case that actually happens: a shop
  /// hires somebody new on a tablet where the last person closed everything.
  Future<void> restoreAll() async {
    if (state.isEmpty) return;
    state = const {};
    await _prefs.remove(_key);
  }
}
