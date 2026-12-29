/// Picking the library mod a patch goes into (`docs/patch-destinations.md` §3): the library searched and ranked, never
/// shortened, with nothing picked for the user.
///
/// A row that can't take the patch is greyed with why, never hidden. A pick is checked as it is made, and a refusal
/// shows under the list. A picked mod that already holds a patch from the same page says so. None of it picks anything.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../services/log/logger.dart';
import '../../services/patch_destination_ranking.dart';
import '../../services/patch_refusal.dart';
import '../../utils/member_names.dart' show modCharacterName;
import '../../utils/zzz_characters.dart';
import 'mod_thumb.dart';
import 'question_parts.dart';

final _log = Logger('install');

/// Why [mod] can't take the patch, checked as it is picked; null when it can.
typedef LibraryPickCheck = Future<PatchRefused?> Function(ModInfo mod);

/// One list's pick and its check, kept by the window so a card closed and opened again shows the same pick.
class LibraryPick extends ChangeNotifier {
  LibraryPick({this.check});

  final LibraryPickCheck? check;

  /// What the search box holds.
  final TextEditingController search = TextEditingController();

  ModInfo? _picked;
  PatchRefused? _refused;
  bool _checking = false;
  int _asked = 0;
  bool _disposed = false;

  ModInfo? get picked => _picked;

  /// Why the pick can't take the patch.
  PatchRefused? get refused => _refused;

  bool get checking => _checking;

  /// A pick that has passed its check.
  bool get ready => _picked != null && !_checking && _refused == null;

  /// Picks [mod] and checks it. A pick made while an earlier one is checked replaces it, and the earlier check's answer
  /// is dropped.
  Future<void> pick(ModInfo mod) async {
    final asked = ++_asked;
    _picked = mod;
    _refused = null;
    final check = this.check;
    _checking = check != null;
    notifyListeners();
    if (check == null) return;
    PatchRefused? refused;
    try {
      refused = await check(mod);
    } catch (e) {
      // The finish checks again before anything is written, so a check that could not run refuses nothing here.
      _log.warning('could not check a picked mod for the patch', error: e, fields: {'mod': mod.id});
    }
    if (_disposed || asked != _asked) return;
    _refused = refused;
    _checking = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    search.dispose();
    super.dispose();
  }
}

/// The list itself, over [pick]. [library] is every mod it may offer, in no order; [ranks] put them in order.
///
/// [patchName] is the patch as its refusal sentence names it. [characterId] and [author] are the patch's, for the
/// "Same character" and "Same author" hints. [assets] words the files hint for a patch of game files alone.
/// [patchModId] and [patchFileId] are the patch's own page and file: a mod already holding that file is greyed, and a
/// picked mod holding a patch from that page gets the same-page note.
class LibraryModPicker extends StatelessWidget {
  const LibraryModPicker({
    super.key,
    required this.pick,
    required this.library,
    required this.patchName,
    this.ranks = const <DestinationRank>[],
    this.assets = false,
    this.characterId,
    this.author,
    this.patchModId,
    this.patchFileId,
  });

  final LibraryPick pick;
  final List<ModInfo> library;
  final String patchName;
  final List<DestinationRank> ranks;
  final bool assets;
  final String? characterId;
  final String? author;
  final int? patchModId;
  final int? patchFileId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([pick, pick.search]),
        builder: (context, _) => _list(context),
      );

  Widget _list(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final needle = pick.search.text.trim().toLowerCase();
    final rows = [
      for (final row in _ordered())
        if (needle.isEmpty || _searchable(loc, row.mod).any((field) => field.toLowerCase().contains(needle))) row,
    ];
    final picked = pick.picked;
    final refused = pick.refused;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        QuestionSearchField(hint: loc.t('mods.patch_modal.search'), controller: pick.search),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(loc.t('mods.patch_install.destination_no_match'), style: text.bodySmall?.copyWith(color: palette.text3)),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: SingleChildScrollView(
              child: ChoiceGroup(
                label: loc.t('mods.patch_modal.list_label'),
                children: [for (final row in rows) _row(context, row.mod, row.rank)],
              ),
            ),
          ),
        if (refused != null)
          ProblemBox(
            loc.t(refused.messageKey, params: {'patch': patchName, 'mod': refused.mod, 'file': refused.file ?? ''}),
            key: const ValueKey('library-pick-refused'),
          ),
        if (picked != null && refused == null && _holdsPatchOfPage(picked))
          Text(
            loc.t('mods.patch_modal.same_page', params: {'mod': picked.name}),
            key: const ValueKey('library-pick-same-page'),
            style: text.bodySmall?.copyWith(color: palette.textProse),
          ),
        Text(loc.t('mods.patch_modal.list_note'), style: text.bodySmall?.copyWith(color: palette.text3)),
      ],
    );
  }

  Widget _row(BuildContext context, ModInfo mod, DestinationRank? rank) {
    final loc = context.loc;
    final blocked = _blocked(mod);
    final hints = blocked != null ? const <String>[] : _hints(loc, mod, rank);
    final sub = blocked != null
        ? loc.t(blocked)
        : [modCharacterName(mod, loc), ?mod.author, ?mod.origin?.base?.versionLabel].join(' · ');
    return PickRow(
      selected: blocked == null && mod.id == pick.picked?.id,
      onTap: blocked != null ? null : () => pick.pick(mod),
      leading: ModThumb(mod: mod, width: 40, height: 28, radius: 5),
      title: mod.name,
      subtitle: sub,
      hints: [for (final hint in hints) DashedHint(hint)],
      semanticsLabel: [mod.name, sub, ...hints].join(', '),
    );
  }

  /// The l10n key of why [mod] can't take the patch at all, so its row is greyed; null for a row that can be picked.
  ///
  /// A mod already holding the patch's own file has nothing to gain from it. A mod recorded as a patch with nothing
  /// named under it has a patch at the bottom of its stack, where a base belongs, so one placed on top would make the
  /// record read that patch as the base (`docs/origin-tracking.md`, Adding a patch by hand).
  String? _blocked(ModInfo mod) {
    final origin = mod.origin;
    if (origin == null) return null;
    if (origin.holdsFile(patchModId, patchFileId)) return 'mods.resolve.file_in_folder';
    if (origin.needsBase) return 'mods.resolve.step3_name_base_first';
    return null;
  }

  /// Whether [mod] holds a patch from the patch's own page: the new one goes on top as a patch of its own.
  bool _holdsPatchOfPage(ModInfo mod) {
    final page = patchModId;
    final downloads = mod.origin?.downloads ?? const [];
    return page != null && downloads.skip(1).any((layer) => layer.modId == page);
  }

  /// Everything the row shows, which is everything the search matches.
  List<String> _searchable(AppLocalizations loc, ModInfo mod) => [
        mod.name,
        ?mod.author,
        ?mod.origin?.base?.versionLabel,
        modCharacterName(mod, loc),
      ];

  /// What puts a row where it is, in order: the author's own requirement, the files it holds, the same author; the same
  /// character only when nothing else is said, and never for a built-in category or Unassigned.
  List<String> _hints(AppLocalizations loc, ModInfo mod, DestinationRank? rank) {
    final author = this.author;
    final hints = <String>[
      if (rank != null && rank.requiredByAuthor) loc.t('mods.patch_install.destination_required'),
      if (rank != null && rank.matched > 0)
        assets
            ? loc.plural('mods.patch_install.destination_match', rank.fingerprint,
                params: {'matched': '${rank.matched}', 'count': '${rank.fingerprint}'})
            : loc.plural('mods.patch_modal.match_ini', rank.fingerprint,
                params: {'matched': '${rank.matched}', 'count': '${rank.fingerprint}'}),
      if (author != null && mod.author != null && author.toLowerCase() == mod.author!.toLowerCase())
        loc.t('mods.patch_modal.hint_same_author'),
    ];
    final character = characterId;
    if (hints.isEmpty && character != null && character == mod.characterId && characterById(character) != null) {
      hints.add(loc.t('mods.patch_modal.hint_same_character'));
    }
    return hints;
  }

  /// [library] in ranked order, each mod with its standing if it has one. Nothing is dropped: a mod the ranking never
  /// covered keeps its place at the end.
  List<({ModInfo mod, DestinationRank? rank})> _ordered() {
    if (ranks.isEmpty) return [for (final mod in library) (mod: mod, rank: null)];
    final byId = {for (final mod in library) mod.id: mod};
    final placed = <String>{};
    final ordered = <({ModInfo mod, DestinationRank? rank})>[];
    for (final rank in ranks) {
      final mod = byId[rank.modId];
      if (mod == null) continue;
      ordered.add((mod: mod, rank: rank));
      placed.add(mod.id);
    }
    for (final mod in library) {
      if (!placed.contains(mod.id)) ordered.add((mod: mod, rank: null));
    }
    return ordered;
  }
}
