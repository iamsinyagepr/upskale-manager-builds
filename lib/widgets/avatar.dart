import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';

/// A person's face, or their initials until there is one.
///
/// **The photo is the point, and the photo does not exist yet.** A driver
/// walking into a shop to collect an order is a stranger to whoever is behind
/// the counter, and "Thabo, motorcycle" does not tell them which of the three
/// people at the door it is. `drivers` has no image column and nothing uploads
/// one, so this draws initials on a colour derived from the name — stable, so
/// the same driver is the same colour every time, which is a weak identifier
/// but a real one.
///
/// When the column lands, pass [imageUrl] and everything that uses this gets
/// the photo without moving.
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.size = 40,
  });

  final String name;
  final String? imageUrl;
  final double size;

  /// Two letters at most: first name and surname where there are two words,
  /// otherwise the first letter. Anything longer stops being readable at 40px.
  String get _initials {
    final words = name.trim().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    if (words.isEmpty) return '?';
    if (words.length == 1) return words.first.characters.first.toUpperCase();
    return (words.first.characters.first + words.last.characters.first)
        .toUpperCase();
  }

  /// Derived from the name, so it never changes for the same person and two
  /// drivers in the same shop are unlikely to match.
  Color get _colour {
    var hash = 0;
    for (final unit in name.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return _palette[hash % _palette.length];
  }

  static const _palette = [
    Color(0xFF396952),
    Color(0xFF2F5D7C),
    Color(0xFF7C4F2F),
    Color(0xFF5C3F7C),
    Color(0xFF7C2F4F),
    Color(0xFF3F7C6A),
  ];

  @override
  Widget build(BuildContext context) {
    final url = imageUrl;

    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _colour,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.secondary),
      ),
      child: url == null
          ? Center(
              child: Text(
                _initials,
                style: AppText.labelStrong.copyWith(
                  color: AppColors.inkOn(_colour),
                  fontSize: size * 0.36,
                ),
              ),
            )
          : Image.network(
              url,
              fit: BoxFit.cover,
              // A face that fails to load must not leave a hole where the
              // identifier was — fall back to the initials that were there
              // before the photo existed.
              errorBuilder: (context, _, _) => Center(
                child: Text(
                  _initials,
                  style: AppText.labelStrong.copyWith(
                    color: AppColors.inkOn(_colour),
                    fontSize: size * 0.36,
                  ),
                ),
              ),
            ),
    );
  }
}
