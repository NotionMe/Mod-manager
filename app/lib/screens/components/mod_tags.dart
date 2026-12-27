import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/state_providers.dart';
import 'zenith_controls.dart';

/// A mod's tags as badges. Pressing one opens All mods narrowed to it (`docs/command-palette.md` §8).
class ModTags extends ConsumerWidget {
  const ModTags(this.tags, {super.key});

  final List<String> tags;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tone = ZenithPalette.of(context).badgeNeutral;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final tag in tags)
          ZenithBadge(
            label: tag,
            tone: tone,
            tooltip: context.loc.t('library.details.tag_tooltip', params: {'tag': tag}),
            onTap: () => openAllModsFiltered(ref, AllModsFilter.all, tag: tag),
          ),
      ],
    );
  }
}
