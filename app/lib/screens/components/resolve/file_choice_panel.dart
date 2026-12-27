import 'package:material_ui/material_ui.dart';

import '../../../core/palette.dart';
import '../../../core/type_scale.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/gamebanana/gamebanana.dart';
import '../../../services/gamebanana/file_selection.dart';
import '../../../services/origin_resolution.dart';
import '../../../utils/byte_format.dart';
import '../question_parts.dart';
import '../zenith_controls.dart';
import 'resolve_fragments.dart';

/// "Which file of it?": the ranked candidate rows, one picked at most, and what each hint claims.
///
/// **Stateless, because the selection is the caller's.** Save reads it, and a
/// panel that owned it would have to be asked back for it.
///
/// The rules it carries are about what a row is allowed to say:
///
/// - **Every suggestion says why.** A ranking with no visible reason is
///   indistinguishable from a ranking with a wrong one, and the user is the
///   only one who can tell them apart.
/// - **"On record" and "our best guess" are different claims**,
///   so "on record" is a filled badge and a guess a dashed hint.
/// - **A banked hash *settles* the question rather than hiding it.** The rows
///   stay so the user can see what it resolved to and disagree; what changes is
///   that they no longer have to decide.
class FileChoicePanel extends StatelessWidget {
  const FileChoicePanel({
    super.key,
    required this.resolution,
    required this.selectedFileId,
    required this.onSelected,
    required this.groupLabel,
    this.recordedFileId,
    this.heldFileIds = const <int>{},
    this.heading,
    this.maxHeight = 230,
    this.extraChoice,
  });

  final FileResolution resolution;

  /// The file the sidecar already names, marked **on record**. Null while the
  /// panel is pointed at a mod the block does not describe.
  final int? recordedFileId;

  /// Files another layer of the folder records. Their rows are greyed, with
  /// "Already in this folder" under them, and cannot be picked: picked, one
  /// download would be recorded twice. A page is never refused, only its file.
  final Set<int> heldFileIds;

  final int? selectedFileId;

  /// The chosen file and whether that choice is `exact`: a banked-hash row, or the row already recorded at `exact`.
  /// Null greys every row and takes no pick.
  final void Function(GbFile file, bool isExact)? onSelected;

  /// What a screen reader calls the radio group.
  final String groupLabel;

  final String? heading;

  /// Bounded and separately scrollable, so whatever sits beneath stays one click away rather than sliding off:
  /// a captured profile publishes six current files beside eight archived ones, and every one of them is a row here.
  final double maxHeight;

  /// One more choice under the files, outside their scrolling list and in the same radio group,
  /// so the arrow keys and a screen reader reach it as one of the rows.
  final Widget? extraChoice;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    if (resolution.isEmpty) {
      final notice = resolveNotice(context, loc.t('mods.resolve.no_files'), Icons.block);
      return switch (extraChoice) {
        final extra? => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [notice, ChoiceGroup(label: groupLabel, children: [extra])],
          ),
        null => notice,
      };
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (heading case final text?)
          Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
        if (resolution.isSettled)
          resolveNotice(
            context,
            loc.t('mods.resolve.settled'),
            Icons.check_circle_outline,
            // Not the amber of a caveat: this one is the answer.
            // It is still only a match, since md5 is a matching key and never verification.
            colour: palette.accent,
          ),
        ChoiceGroup(
          label: groupLabel,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    for (final candidate in resolution.candidates)
                      _FileRow(
                        candidate: candidate,
                        held: heldFileIds.contains(candidate.file.idRow),
                        recorded: recordedFileId == candidate.file.idRow,
                        selectedFileId: selectedFileId,
                        onSelected: onSelected,
                      ),
                  ],
                ),
              ),
            ),
            ?extraChoice,
          ],
        ),
      ],
    );
  }
}

/// One published file: the filename in mono with its variant and upload date under it and its badges after that,
/// the hint that says why it is ranked, and its size at the right.
class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.candidate,
    required this.held,
    required this.recorded,
    required this.selectedFileId,
    required this.onSelected,
  });

  final ResolveCandidate candidate;
  final bool held;
  final bool recorded;
  final int? selectedFileId;
  final void Function(GbFile file, bool isExact)? onSelected;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final type = ZenithType.of(context);
    final file = candidate.file;
    final selected = !held && selectedFileId == file.idRow;
    final reason = switch (candidate.reason) {
      FileMatchReason.archiveHash => loc.t('mods.resolve.reason_hash'),
      FileMatchReason.folderName => loc.t('mods.resolve.reason_folder'),
      FileMatchReason.installDate => loc.t('mods.resolve.reason_date'),
      FileMatchReason.onlyFile => loc.t('mods.resolve.reason_only'),
      FileMatchReason.none => null,
    };
    final badges = <Widget>[
      if (recorded) ZenithBadge(label: loc.t('mods.resolve.on_record'), tone: palette.badgeOn, small: true),
      if (file.isArchived) ZenithBadge(label: loc.t('marketplace.badge_archived'), tone: palette.badgeNeutral, small: true),
    ];
    final detail = fileDisplayDetail(file);
    final quiet = text.bodySmall?.copyWith(color: palette.text3);

    return LayoutBuilder(
      builder: (context, constraints) {
        // On a narrow row the hint goes under the name too, so the name keeps its room.
        final under = constraints.maxWidth < 484;
        final hint = reason == null ? null : DashedHint(reason);
        return ChoiceRowFrame(
          look: ChoiceRowLook.field,
          selected: selected,
          onTap: switch (onSelected) {
            final pick? when !held => () => pick(file, candidate.isExact),
            _ => null,
          },
          trailing: [
            if (!under && hint != null)
              ConstrainedBox(constraints: BoxConstraints(maxWidth: constraints.maxWidth * .4), child: hint),
            SizedBox(
              width: 52,
              child: Text(
                switch (file.filesize) {
                  final bytes? => formatBytes(bytes),
                  null => '',
                },
                textAlign: TextAlign.right,
                style: type.monoSmall.copyWith(color: palette.text3),
              ),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(fileDisplayName(file), style: type.mono.copyWith(color: palette.text)),
              // The author's label sits under the filename rather than replacing it:
              // it is free text and often a sentence, so leading with it would hide which file the row is.
              Text.rich(
                TextSpan(children: [
                  if (detail != null)
                    TextSpan(text: detail)
                  else
                    TextSpan(text: loc.t('library.history.no_variant'), style: const TextStyle(fontStyle: FontStyle.italic)),
                  if (file.dateAdded case final date?)
                    TextSpan(text: ' · ${loc.t('library.details.uploaded_on', params: {'date': formatResolveDate(date)})}'),
                ]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: quiet,
              ),
              if (held) Text(loc.t('mods.resolve.file_in_folder'), style: quiet),
              if (badges.isNotEmpty || (under && hint != null))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(spacing: 6, runSpacing: 4, children: [...badges, if (under) ?hint]),
                ),
            ],
          ),
        );
      },
    );
  }
}
