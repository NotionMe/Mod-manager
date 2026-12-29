import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/palette.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/gamebanana/gamebanana.dart';
import '../../../services/gamebanana/content_filter.dart';
import '../../../utils/gamebanana_url.dart';
import '../../../utils/state_providers.dart';
import '../marketplace/gb_thumbnail.dart';
import '../zenith_controls.dart';
import 'resolve_fragments.dart';

/// [name] as a first search term.
///
/// A mod's name is a folder name out of an archive, so it routinely arrives as
/// `Ellen_Joe_Cheongsam` — which finds nothing, leaving the user to retype what
/// the app already knew. Underscores are the one substitution a filename makes
/// for a space, so they are the one thing undone here.
///
/// **A first guess, not a parse.** Hyphens, dots and version suffixes are how
/// mod pages are genuinely titled ("Ellen - Swimsuit v1.2"), and stripping them
/// would change the words rather than restore them. The box is editable either
/// way, and a clever guess that drops half the name is worse than a plain one.
String searchSeedFromName(String name) =>
    name.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// What a GameBanana search box holds: a pasted mod page link, which names the mod without searching; a pasted `/dl/`
/// file link, which can't name one, since it is a file id in a different id space and neither API says which mod owns
/// it; or words to search for, when both are null and false.
({int? modId, bool fileLink}) readModSearch(String query) {
  final trimmed = query.trim();
  if (gameBananaModIdFromUrl(trimmed) case final id?) return (modId: id, fileLink: false);
  return (modId: null, fileLink: gameBananaFileIdFromUrl(trimmed) != null);
}

/// The content filter as a search for a mod the user means to name applies it: blurred, never left out. Elsewhere
/// `hide` drops a flagged mod from a listing; doing that here would make that mod impossible to name, with no hint as
/// to why.
ContentTreatment searchTreatment(GbMod mod, ContentFilterMode filter) => contentTreatment(
      mod.visibility ?? GbVisibility.warn,
      filter == ContentFilterMode.hide ? ContentFilterMode.blur : filter,
    );

/// "Which remote mod is this?" — the search box, its results, and the two ways
/// a pasted url is answered without searching at all.
///
/// **It owns its own search state.** Both callers want identical behaviour and
/// neither wants to hold a controller, a results list, an in-flight flag and an
/// error for a question this widget is the whole of.
///
/// Two rules it carries rather than the caller:
///
/// - **The content filter degrades to blur here, never to omit.** Elsewhere
///   `hide` drops a flagged mod from a listing; doing that in a search the user
///   is running to identify a mod they *already own* would make that mod
///   permanently unresolvable, with no hint as to why.
/// - **A pasted `/dl/` link cannot name a mod.** It is a file id in a different
///   id space and neither GameBanana API can say which mod owns it, so this
///   says so rather than searching for the url as though it were a mod name.
class IdentitySearchPanel extends ConsumerStatefulWidget {
  const IdentitySearchPanel({
    super.key,
    required this.seed,
    required this.onPicked,
    this.refusedIds = const <int>{},
  });

  /// What the box starts with — the mod's name, normally. It is the best
  /// available guess and the user edits it. Passed through
  /// [searchSeedFromName] here rather than by each caller, so both dialogs
  /// search the same thing.
  final String seed;

  /// A mod page the user chose, with its search result when it came from one (a pasted link has none).
  final void Function(int modId, GbMod? result) onPicked;

  /// Pages that cannot be picked: a page already recorded as a patch in the folder, when another patch is added.
  /// Their rows are greyed with "Already added", and a pasted link to one says so.
  final Set<int> refusedIds;

  @override
  ConsumerState<IdentitySearchPanel> createState() =>
      _IdentitySearchPanelState();
}

class _IdentitySearchPanelState extends ConsumerState<IdentitySearchPanel> {
  final TextEditingController _controller = TextEditingController();

  List<GbMod>? _results;
  Object? _error;
  bool _searching = false;

  /// Set when a pasted url is a `/dl/` file link — which cannot name a mod.
  bool _pastedFileLink = false;

  /// Set when a pasted url names one of [IdentitySearchPanel.refusedIds].
  bool _pastedRefused = false;

  @override
  void initState() {
    super.initState();
    _controller.text = searchSeedFromName(widget.seed);
    _search();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _controller.text.trim();
    setState(() {
      _pastedFileLink = false;
      _pastedRefused = false;
      _error = null;
    });

    final pasted = readModSearch(query);
    // A pasted mod page resolves without searching at all.
    if (pasted.modId case final pastedId?) {
      if (widget.refusedIds.contains(pastedId)) {
        setState(() {
          _pastedRefused = true;
          _results = const <GbMod>[];
        });
        return;
      }
      widget.onPicked(pastedId, null);
      return;
    }
    if (pasted.fileLink) {
      setState(() {
        _pastedFileLink = true;
        _results = const <GbMod>[];
      });
      return;
    }
    if (query.isEmpty) return;

    setState(() => _searching = true);
    try {
      final page = await ref.read(gameBananaClientProvider).searchMods(query);
      if (!mounted) return;
      setState(() {
        _results = page.records;
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _searching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                autofocus: true,
                onSubmitted: (_) => _search(),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text),
                decoration: InputDecoration(
                  hintText: loc.t('mods.resolve.search_hint'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 16),
                ),
              ),
            ),
            OutlinedButton(onPressed: _search, child: Text(loc.t('mods.resolve.search_button'))),
          ],
        ),
        if (_pastedFileLink)
          resolveNotice(context, loc.t('mods.resolve.paste_is_file_link'), Icons.link_off)
        else if (_pastedRefused)
          resolveNotice(context, loc.t('mods.resolve.patch_already_pasted'), Icons.layers_outlined)
        else if (_searching)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4))),
          )
        else if (_error != null)
          resolveNotice(context, loc.t('mods.resolve.load_failed'), Icons.cloud_off)
        else if (_results?.isEmpty ?? false)
          resolveNotice(context, loc.t('mods.resolve.no_results'), Icons.search_off)
        else if (_results case final results?)
          // Bounded for the same reason as the file list: search returns up to
          // fifteen, and whatever the caller puts underneath has to stay one
          // click away.
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 300),
            child: ListView.separated(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: results.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, i) => _row(results[i]),
            ),
          ),
      ],
    );
  }

  Widget _row(GbMod mod) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final filter = ref.watch(contentFilterProvider);
    final treatment = searchTreatment(mod, filter);
    final refused = widget.refusedIds.contains(mod.idRow);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: palette.line));
    final detail = [
      if (mod.submitter?.name case final by? when by.isNotEmpty) by,
      ?mod.subCategory?.name,
    ].join(' · ');

    return Opacity(
      opacity: refused ? .5 : 1,
      child: Material(
        color: palette.field,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          hoverColor: palette.rowHover,
          onTap: refused ? null : () => widget.onPicked(mod.idRow, mod),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              spacing: 12,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: GbThumbnail(
                    image: mod.images.isEmpty ? null : mod.images.first,
                    treatment: treatment,
                    width: 64,
                    height: 40,
                    minWidth: 220,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        mod.name ?? '#${mod.idRow}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text),
                      ),
                      if (detail.isNotEmpty)
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3),
                        ),
                    ],
                  ),
                ),
                if (refused) ZenithBadge(label: loc.t('mods.resolve.patch_already'), tone: palette.badgeNeutral, small: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
