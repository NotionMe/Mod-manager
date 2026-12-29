/// The patch window, "This looks like a patch" (board `PatchModal`): where a patch-shaped download goes, in two contexts.
///
/// An install's: into a mod the library already has, or as a new mod made of the mod it patches with the patch on top,
/// whose card names that mod and one of its files before Install is live, since a patch is installed only over its base.
/// An update's (`docs/update-runs.md` §6): on top of the mod the update is for, preselected, since the user picked this file for that mod,
/// or into a different mod the library has. There is no new mod here, since an update has a mod.
///
/// Either way the library list is every mod but the addons, ordered by how well each answers for the patch and never shortened, and nothing in it is picked for the user (`docs/patch-destinations.md` §3).
/// Its hints say what puts a row where it is and decide nothing.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/mod_download.dart';
import '../../models/origin_enums.dart';
import '../../services/patch_refusal.dart';
import '../../utils/byte_format.dart';
import '../components/base_picker.dart';
import '../components/library_mod_picker.dart';
import '../components/question_parts.dart';
import '../components/zenith_dialog.dart';
import 'patch_install_prompt.dart';
import 'window_answer.dart';

/// How many missing names the disclosure lists before "and N more".
const int _missingShown = 7;

/// The archive the patch was downloaded in, for the window's subtitle.
class PatchSource {
  const PatchSource({required this.fileName, this.bytes});

  final String fileName;

  /// The archive's size, when known.
  final int? bytes;
}

/// Which of the two the patch window is.
sealed class PatchModalContext {
  const PatchModalContext({required this.library, this.source});

  /// Every folder in the library but the addons', tracked or not: a destination needs no remote identity of its own.
  final List<ModInfo> library;

  final PatchSource? source;
}

/// An install that found one or more patches among the mods it is about to create.
final class PatchInstallContext extends PatchModalContext {
  const PatchInstallContext({
    required this.subjects,
    required super.library,
    super.source,
    this.combined = false,
    this.characterId,
    this.patchAuthor,
  });

  final List<PatchInstallSubject> subjects;

  /// The folder picker chose One mod, so the patch cannot go into a mod already in the library.
  final bool combined;

  /// The install's character: the header's ground, and "Same character" on a row.
  final String? characterId;

  /// Who made the patch, when the page said: "Same author" on a row.
  final String? patchAuthor;
}

/// An update of [mod] whose download looks like a patch.
final class PatchUpdateContext extends PatchModalContext {
  const PatchUpdateContext({
    required this.mod,
    required this.subject,
    required super.library,
    super.source,
    this.reinstall = false,
  });

  final ModInfo mod;

  /// The download, as the rows and the disclosure read it. Its [PatchInstallSubject.destinations] rank the library.
  final PatchInstallSubject subject;

  /// A reinstall's download, the file [mod] holds, whose window says so in its own words.
  final bool reinstall;
}

/// Opens the patch window for an install: a destination per planned mod name, declined for Don't install, and null when closed without an answer.
Future<WindowAnswer<Map<String, PatchDestination>>?> showInstallPatchModal(BuildContext context, PatchInstallContext question) =>
    showDialog<WindowAnswer<Map<String, PatchDestination>>>(
      context: context,
      // A patch installed without an answer is a folder that does nothing until the user acts, so a stray tap outside does not close it.
      barrierDismissible: false,
      builder: (_) => PatchModal(question: question),
    );

/// Opens the patch window for an update: the id of the folder the patch goes on top of, the updated mod's or a different one's, and declined for Skip this update.
/// Null when closed without an answer, which leaves the question waiting.
Future<WindowAnswer<String>?> showUpdatePatchModal(BuildContext context, PatchUpdateContext question) =>
    showDialog<WindowAnswer<String>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PatchModal(question: question),
    );

/// The window itself, for both contexts. It pops what [showInstallPatchModal] and [showUpdatePatchModal] return.
class PatchModal extends StatefulWidget {
  const PatchModal({super.key, required this.question});

  final PatchModalContext question;

  @override
  State<PatchModal> createState() => _PatchModalState();
}

/// Where one subject's answer stands.
enum _Mode {
  /// Into a mod the library already has; for an update, a different one.
  library,

  /// An install's new mod of its own; an update's own mod, the patch on top.
  own,
}

class _PatchModalState extends State<PatchModal> {
  final Map<String, _Mode> _modes = {};

  /// Each subject's library list, and for an install its new-mod card's base, kept while the card is closed.
  final Map<String, LibraryPick> _picks = {};
  final Map<String, BaseChoice> _bases = {};

  /// Why a subject's earlier answer could not be carried out, shown at the top of that answer's card until a new pick is made in it.
  final Map<String, PatchRefused> _refused = {};

  final Set<String> _missingOpen = {};

  /// A question asked again opens on the user's earlier answers, which are theirs and not guesses; a refused one's card is chosen with nothing picked in it.
  @override
  void initState() {
    super.initState();
    final question = _question;
    final byId = {for (final mod in question.library) mod.id: mod};
    for (final subject in _subjects) {
      final name = subject.modName;
      final pick = _picks[name] = LibraryPick(check: question is PatchInstallContext ? subject.check : null);
      pick.addListener(() => _picked(name, pick.picked != null));
      if (question is! PatchInstallContext) continue;
      final base = _bases[name] = BaseChoice(suggested: subject.suggestedBases, heldFileIds: {?subject.patchFileId});
      base.addListener(() => _picked(name, base.modId != null));

      final refused = subject.refused;
      if (refused != null) _refused[name] = refused;
      switch (subject.previous) {
        case InstallIntoMod(:final modId) when _canOfferLibrary(subject):
          _modes[name] = _Mode.library;
          if (refused == null && byId[modId] != null) pick.pick(byId[modId]!);
        case final InstallAsNewMod named:
          _modes[name] = _Mode.own;
          if (refused == null) base.restore(modId: named.base.modId!, name: named.baseName, file: named.baseFile);
        case InstallIntoMod() || null:
          break;
      }
    }
  }

  /// A change in [name]'s picks: a new pick takes the earlier refusal away, and the footer reads the picks again.
  void _picked(String name, bool picked) {
    if (!mounted) return;
    setState(() {
      if (picked) _refused.remove(name);
    });
  }

  @override
  void dispose() {
    for (final pick in _picks.values) {
      pick.dispose();
    }
    for (final base in _bases.values) {
      base.dispose();
    }
    super.dispose();
  }

  PatchModalContext get _question => widget.question;

  List<PatchInstallSubject> get _subjects => switch (_question) {
        PatchInstallContext(:final subjects) => subjects,
        PatchUpdateContext(:final subject) => [subject],
      };

  bool get _update => _question is PatchUpdateContext;

  bool _canOfferLibrary(PatchInstallSubject subject) => switch (_question) {
        PatchInstallContext(:final combined, :final library) => !combined && !subject.combined && library.isNotEmpty,
        PatchUpdateContext(:final library, :final mod) => library.any((m) => m.id != mod.id),
      };

  _Mode _modeOf(PatchInstallSubject subject) =>
      _modes[subject.modName] ?? (_update ? _Mode.own : (_canOfferLibrary(subject) ? _Mode.library : _Mode.own));

  /// An install's new mod needs the mod it patches and one of its files, since a patch is installed only over its base;
  /// an update's own mod is an answer as it is.
  bool _answered(PatchInstallSubject subject) => switch (_modeOf(subject)) {
        _Mode.own => _update || (_bases[subject.modName]?.ready ?? false),
        _Mode.library => _picks[subject.modName]!.ready,
      };

  void _confirm() {
    if (!_subjects.every(_answered)) return;
    final question = _question;
    switch (question) {
      case PatchUpdateContext(:final mod, :final subject):
        final into = _modeOf(subject) == _Mode.own ? mod : _picks[subject.modName]!.picked!;
        Navigator.of(context).pop(WindowAnswer(into.id));
      case PatchInstallContext():
        Navigator.of(context).pop(WindowAnswer<Map<String, PatchDestination>>({
          for (final subject in _subjects)
            subject.modName: switch (_modeOf(subject)) {
              _Mode.library => _intoMod(_picks[subject.modName]!.picked!),
              _Mode.own => _newMod(_bases[subject.modName]!),
            },
        }));
    }
  }

  static InstallIntoMod _intoMod(ModInfo mod) => InstallIntoMod(modId: mod.id, modName: mod.name, characterId: mod.characterId);

  /// The new-mod answer from [base]: the mod at `user`, since the user named it, until the install writes its file.
  static InstallAsNewMod _newMod(BaseChoice base) {
    final file = base.file!;
    return InstallAsNewMod(
      base: ModDownload(
        // No role: the write that puts this layer in place sets the role from the position.
        modId: base.modId,
        modIdConfidence: OriginConfidence.user,
        name: base.modName,
        versionConfidence: OriginConfidence.unknown,
      ).withFile(file, confidence: OriginConfidence.user),
      baseName: base.modName,
      baseFile: file,
    );
  }

  void _decline() => Navigator.of(context).pop(switch (_question) {
        PatchUpdateContext() => const WindowAnswer<String>.declined(),
        PatchInstallContext() => const WindowAnswer<Map<String, PatchDestination>>.declined(),
      });

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final subjects = _subjects;
    final question = _question;
    final many = subjects.length > 1;

    final String title;
    final String leave;
    String label;
    String? status;
    switch (question) {
      case PatchUpdateContext(:final subject, :final reinstall):
        title = loc.t(reinstall ? 'mods.patch_modal.title_reinstall' : 'mods.patch_modal.title_update');
        leave = loc.t(reinstall ? 'mods.patch_modal.skip_reinstall' : 'mods.patch_modal.skip_update');
        final pick = _picks[subject.modName]!;
        (label, status) = switch (_modeOf(subject)) {
          _Mode.own => (loc.t('mods.patch_modal.go_on_top'), null),
          _Mode.library when pick.ready => (loc.t('mods.patch_modal.go_patch', params: {'mod': pick.picked!.name}), null),
          _Mode.library => (loc.t('mods.patch_modal.go_patch_disabled'), loc.t('mods.patch_modal.status_pick_mod')),
        };
      case PatchInstallContext():
        title = loc.t(many ? 'mods.patch_modal.title_many' : 'mods.patch_modal.title');
        leave = loc.t('mods.patch_modal.dont_install');
        if (many) {
          final done = subjects.where(_answered).length;
          label = loc.t('mods.patch_modal.go_install');
          status = done == subjects.length
              ? null
              : loc.t('mods.patch_modal.status_answered', params: {'done': '$done', 'total': '${subjects.length}'});
        } else {
          final subject = subjects.single;
          final pick = _picks[subject.modName]!;
          final base = _bases[subject.modName]!;
          (label, status) = switch (_modeOf(subject)) {
            _Mode.library when pick.ready => (loc.t('mods.patch_modal.go_patch', params: {'mod': pick.picked!.name}), null),
            // Being checked, the pick says nothing yet; a refused one says why under the list.
            _Mode.library when pick.picked != null && pick.refused == null => (loc.t('mods.patch_modal.go_install'), null),
            _Mode.library => (loc.t('mods.patch_modal.go_install'), loc.t('mods.patch_modal.status_pick_mod')),
            _Mode.own when base.ready => (loc.t('mods.patch_modal.go_new'), null),
            _Mode.own when base.modId != null => (
                loc.t('mods.patch_modal.go_install'),
                loc.t('mods.base_picker.status_pick_file', params: {'mod': base.modName ?? '#${base.modId}'}),
              ),
            _Mode.own => (loc.t('mods.patch_modal.go_install'), loc.t('mods.base_picker.status_find')),
          };
        }
    }
    final ready = subjects.every(_answered);

    return ZenithDialog.sectioned(
      width: 720,
      title: title,
      leading: switch (question) {
        PatchUpdateContext(:final mod) => QuestionTile(mod: mod),
        PatchInstallContext(:final characterId) => QuestionTile(characterId: characterId),
      },
      subtitleWidget: _subtitle(context),
      closeAlignsStart: false,
      headerPadding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
      footerStart: TextButton(onPressed: _decline, child: Text(leave)),
      actions: [QuestionFooterEnd(status: status, label: label, onPressed: ready ? _confirm : null)],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: many ? 24 : 12,
        children: [for (final subject in subjects) _section(context, subject, named: many)],
      ),
    );
  }

  Widget? _subtitle(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final source = _question.source;
    final where = switch (_question) {
      PatchUpdateContext(:final mod, :final reinstall) =>
        loc.t(reinstall ? 'mods.patch_modal.source_reinstall' : 'mods.patch_modal.source_update', params: {'mod': mod.name}),
      PatchInstallContext() when source == null => null,
      PatchInstallContext() => loc.t('mods.patch_modal.source_gamebanana'),
    };
    final style = Theme.of(context).textTheme.bodySmall!.copyWith(color: palette.text3);
    final rest = [?where, if (source?.bytes case final bytes? when bytes > 0) formatBytes(bytes)];
    if (source == null && rest.isEmpty) return null;
    return Text.rich(
      TextSpan(children: [
        if (source != null) TextSpan(text: source.fileName, style: ZenithType.of(context).mono.copyWith(color: palette.text3)),
        if (rest.isNotEmpty) TextSpan(text: '${source == null ? '' : ' · '}${rest.join(' · ')}'),
      ]),
      style: style,
    );
  }

  /// The patch's character and author, which a library row may share.
  (String?, String?) get _patchOwn => switch (_question) {
        PatchUpdateContext(:final mod) => (mod.characterId, mod.author),
        PatchInstallContext(:final characterId, :final patchAuthor) => (characterId, patchAuthor),
      };

  Widget _section(BuildContext context, PatchInstallSubject subject, {required bool named}) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final mode = _modeOf(subject);
    final question = _question;
    final (character, author) = _patchOwn;
    final own = switch (question) {
      PatchUpdateContext(:final mod) => mod.id,
      PatchInstallContext() => null,
    };
    final libraryCard = ChoiceCard(
      selected: mode == _Mode.library,
      title: loc.t(_update ? 'mods.patch_modal.into_other' : 'mods.patch_modal.into'),
      description: _canOfferLibrary(subject)
          ? loc.t('mods.patch_modal.into_desc')
          : loc.t(switch (question) {
              PatchInstallContext(:final combined) when combined || subject.combined => 'mods.patch_modal.into_combined',
              PatchInstallContext() => 'mods.patch_modal.into_no_library',
              PatchUpdateContext() => 'mods.patch_modal.into_no_other',
            }),
      onTap: _canOfferLibrary(subject) ? () => setState(() => _modes[subject.modName] = _Mode.library) : null,
      body: _withRefusal(
        context,
        subject,
        of: _Mode.library,
        LibraryModPicker(
          pick: _picks[subject.modName]!,
          // An update's own mod is its own card, not a row.
          library: [for (final mod in question.library) if (mod.id != own) mod],
          patchName: subject.modName,
          ranks: subject.destinations,
          assets: subject.kind == PatchKind.assets,
          characterId: character,
          author: author,
          patchModId: subject.patchModId,
          patchFileId: subject.patchFileId,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (named) Text(subject.modName, style: ZenithType.of(context).mono.copyWith(color: palette.text)),
        _intro(context, subject),
        ChoiceGroup(
          label: subject.modName,
          spacing: 12,
          children: [
            if (question case PatchUpdateContext(:final mod, :final reinstall))
              ChoiceCard(
                selected: mode == _Mode.own,
                title: loc.t('mods.patch_modal.on_top', params: {'mod': mod.name}),
                titleTrailing:
                    DashedHint(loc.t(reinstall ? 'mods.patch_modal.on_top_hint_reinstall' : 'mods.patch_modal.on_top_hint')),
                description: loc.t('mods.patch_modal.on_top_desc'),
                onTap: () => setState(() => _modes[subject.modName] = _Mode.own),
              ),
            libraryCard,
            if (question is PatchInstallContext)
              ChoiceCard(
                selected: mode == _Mode.own,
                title: loc.t('mods.patch_modal.new_mod'),
                description: loc.t('mods.patch_modal.new_mod_desc'),
                onTap: () => setState(() => _modes[subject.modName] = _Mode.own),
                body: _withRefusal(
                  context,
                  subject,
                  of: _Mode.own,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      BasePicker(choice: _bases[subject.modName]!),
                      Text(loc.t('mods.patch_modal.new_note'), style: text.bodySmall?.copyWith(color: palette.text3)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// [body], under the reason [subject]'s earlier answer was refused when that answer was this card's ([of]). A refused
  /// library answer whose card can't be offered any more (the library has no mod left) shows its reason on the new-mod
  /// card, the one chosen instead.
  Widget _withRefusal(BuildContext context, PatchInstallSubject subject, Widget body, {required _Mode of}) {
    final refused = _refused[subject.modName];
    final refusedHere = switch (subject.previous) {
      InstallIntoMod() => of == (_canOfferLibrary(subject) ? _Mode.library : _Mode.own),
      InstallAsNewMod() => of == _Mode.own,
      null => false,
    };
    if (refused == null || !refusedHere) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        ProblemBox(
          context.loc.t(refused.messageKey, params: {'patch': subject.modName, 'mod': refused.mod, 'file': refused.file ?? ''}),
          key: ValueKey('patch-refusal-${subject.modName}'),
        ),
        body,
      ],
    );
  }

  /// What the patch is, and the files it expects or brings, behind a disclosure.
  Widget _intro(BuildContext context, PatchInstallSubject subject) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final names = subject.missingFiles;
    final count = names.length;
    final assets = subject.kind == PatchKind.assets;
    final intro = count == 0
        ? loc.t('mods.patch_modal.intro')
        : loc.plural(assets ? 'mods.patch_modal.intro_asset' : 'mods.patch_modal.intro_ini', count,
            params: {'count': '$count'});
    final open = _missingOpen.contains(subject.modName);
    final shown = names.take(_missingShown).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text(intro, style: text.bodyMedium?.copyWith(color: palette.textProse)),
        if (count > 0) ...[
          Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              onTap: () => setState(() => open ? _missingOpen.remove(subject.modName) : _missingOpen.add(subject.modName)),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    Icon(open ? Icons.expand_more_rounded : Icons.chevron_right_rounded, size: 14, color: palette.text2),
                    Text(
                      loc.plural(assets ? 'mods.patch_modal.files_show' : 'mods.patch_modal.missing_show', count,
                          params: {'count': '$count'}),
                      style: text.bodySmall?.copyWith(color: palette.text2),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (open)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: palette.ground,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.outline),
              ),
              child: Text(
                [
                  ...shown,
                  if (count > shown.length) loc.t('mods.patch_modal.missing_more', params: {'count': '${count - shown.length}'}),
                ].join(' · '),
                style: ZenithType.of(context).monoSmall.copyWith(color: palette.text2, height: 1.8),
              ),
            ),
        ],
      ],
    );
  }
}
