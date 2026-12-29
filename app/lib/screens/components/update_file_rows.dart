import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/mod_download.dart';
import '../../services/gamebanana/file_selection.dart';
import '../../services/origin_summary.dart';
import '../../services/update_check.dart';
import '../../utils/byte_format.dart';
import '../dialogs/mod_update_parts.dart' show UpdateHint;
import 'question_parts.dart' show ChoiceRadio;
import 'resolve/resolve_fragments.dart' show formatResolveDate;
import 'zenith_controls.dart' show ZenithBadge;

/// Below this width a file's date and size move under its name, where beside it they would squeeze the name to a
/// column of letters.
const double _narrowRow = 420;

/// A group of [FileRadioRow]s in one rounded box with a line between each, the canvas's `.box` of radio rows.
///
/// [label] names what is chosen, for a screen reader. Arrow keys move focus between the rows, and Space or Enter picks
/// the one that has it.
class FileRadioGroup extends StatelessWidget {
  const FileRadioGroup({super.key, required this.label, required this.rows, this.framed = true});

  final String label;
  final List<Widget> rows;

  /// False inside a card that already has its own box, which draws the rows' lines and nothing around them.
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Semantics(
      container: true,
      role: ui.SemanticsRole.radioGroup,
      label: label,
      child: FocusTraversalGroup(
        child: Container(
          clipBehavior: framed ? Clip.antiAlias : Clip.none,
          decoration: framed
              ? BoxDecoration(
                  color: palette.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: palette.outline),
                )
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, row) in rows.indexed)
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: i == rows.length - 1 ? null : Border(bottom: BorderSide(color: palette.rowDivider)),
                  ),
                  child: row,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One newer file to pick: a radio, the file's name in mono with the author's words for it under it, when it was
/// uploaded, and its size.
///
/// [chip] sits after the name: why the app suggests this file, which says nothing about whether it is the right one.
/// A screen reader hears it, and the size, with the name. A null [onTap] leaves the row as it is and unpressable.
class FileRadioRow extends StatelessWidget {
  const FileRadioRow({
    super.key,
    required this.file,
    required this.selected,
    required this.onTap,
    this.chip,
    this.verticalPadding = 11,
  });

  final GbFile file;
  final bool selected;
  final VoidCallback? onTap;
  final ZenithBadge? chip;

  /// 11 in a dialog of one mod, 9 in the cards of several.
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final type = ZenithType.of(context);
    final date = file.dateAdded;
    final uploaded = date == null ? null : loc.t('mods.update.uploaded', params: {'date': formatResolveDate(date)});
    final size = file.filesize;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      selected: selected,
      enabled: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      label: [
        fileDisplayName(file),
        ?chip?.label,
        ?fileDisplayDetail(file),
        ?uploaded,
        if (size != null) formatBytes(size),
      ].join(', '),
      child: Material(
        color: selected ? palette.rowPicked : Colors.transparent,
        child: InkWell(
          hoverColor: palette.rowHover,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, verticalPadding, 14, verticalPadding),
            child: _FileFacts(
              leading: ChoiceRadio(selected: selected, enabled: onTap != null),
              name: Wrap(
                spacing: 8,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(fileDisplayName(file), style: type.mono.copyWith(color: palette.text)),
                  ?chip,
                ],
              ),
              variant: fileDisplayDetail(file) ?? '',
              uploaded: uploaded,
              size: size,
            ),
          ),
        ),
      ),
    );
  }
}

/// A file's [name] with the author's words under it, and when it was uploaded and its [size] at the right.
/// Below [_narrowRow] the date and size are a line under the words instead.
class _FileFacts extends StatelessWidget {
  const _FileFacts({
    this.leading,
    required this.name,
    required this.variant,
    required this.uploaded,
    required this.size,
    this.note,
  });

  final Widget? leading;
  final Widget name;

  /// A null one draws no line, and an empty one says there is none.
  final String? variant;
  final String? uploaded;
  final int? size;

  /// A line under the rest.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final grey = Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text2);
    final uploaded = this.uploaded;
    final size = this.size == null ? null : formatBytes(this.size!);
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < _narrowRow;
        return Row(
          spacing: 12,
          children: [
            ?leading,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  name,
                  if (variant case final variant?) VariantLine(variant),
                  if (narrow && (uploaded != null || size != null)) Text([?uploaded, ?size].join(' · '), style: grey),
                  if (note case final note?) UpdateHint(note),
                ],
              ),
            ),
            if (!narrow) ...[
              if (uploaded != null) Text(uploaded, style: grey),
              // Kept without a size, so the dates of a list line up.
              SizedBox(
                width: 52,
                child: size == null
                    ? null
                    : Text(
                        size,
                        textAlign: TextAlign.end,
                        style: ZenithType.of(context).monoSmall.copyWith(color: palette.text3),
                      ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// What the author said about a file, in grey and wrapping: the canvas's `.variant`. An empty [text] says there is
/// none, in italics.
class VariantLine extends StatelessWidget {
  const VariantLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final style = Theme.of(context).textTheme.bodySmall;
    if (text.isEmpty) {
      return Text(
        context.loc.t('library.history.no_variant'),
        style: style?.copyWith(color: palette.text3, fontStyle: FontStyle.italic),
      );
    }
    return Text(text, style: style?.copyWith(color: palette.text2));
  }
}

/// What a "You have" block says about the file a mod holds, for [YouHaveBox] and [YouHaveStrip].
///
/// The installed file when the check found its record; otherwise what the mod holds without one: "Marked as current"
/// with the day it was compared by, or what the layer's own record kept of its file ([recordedFile]), else its version
/// label, else that the file is no longer on its page when the check found it gone, and "unknown" otherwise.
class YouHaveParts {
  const YouHaveParts({
    required this.name,
    this.variant,
    this.uploaded,
    this.size,
    this.plainName = false,
    this.note,
  });

  factory YouHaveParts.of(AppLocalizations loc, UpdateCheck check, {ModDownload? recorded}) {
    if (check.installedFile case final file?) {
      final date = file.dateAdded;
      return YouHaveParts(
        name: fileDisplayName(file),
        variant: fileDisplayDetail(file) ?? '',
        uploaded: date == null ? null : loc.t('mods.update.uploaded', params: {'date': formatResolveDate(date)}),
        size: file.filesize,
      );
    }
    if (check.comparedByDate) {
      return YouHaveParts(
        name: loc.t('library.updates.marked_current'),
        plainName: true,
        uploaded: loc.t('library.updates.newest_on', params: {'date': formatResolveDate(check.comparedAgainst!)}),
      );
    }
    if (recordedFile(loc, check, recorded) case final kept?) return kept;
    final recordedLabel = summarizeDownload(recorded).versionLabel;
    return YouHaveParts(
      name: recordedLabel != null && recordedLabel.isNotEmpty
          ? recordedLabel
          : loc.t(check.installedFileGone ? 'library.updates.file_gone' : 'mods.update.unknown_file'),
      plainName: true,
    );
  }

  /// What the layer's own record ([recorded]) kept of its file, for a check that found no published record of it: its
  /// name, variant and upload date. Null when the check found the file or compared by date, or the layer kept no name.
  ///
  /// The note that the file is no longer on its page comes only with a verdict that found it gone
  /// ([UpdateCheck.installedFileGone]).
  static YouHaveParts? recordedFile(AppLocalizations loc, UpdateCheck check, ModDownload? recorded) {
    if (check.installedFile != null || check.comparedByDate || check.outcome == UpdateOutcome.versionUnknown) {
      return null;
    }
    if (recorded case ModDownload(fileId: _?, :final fileName?, :final fileUploadedAt)) {
      return YouHaveParts(
        name: fileName,
        variant: summarizeDownload(recorded).versionLabel ?? '',
        uploaded: fileUploadedAt == null
            ? null
            : loc.t('mods.update.uploaded', params: {'date': formatResolveDate(fileUploadedAt)}),
        note: check.installedFileGone ? loc.t('library.updates.file_gone') : null,
      );
    }
    return null;
  }

  final String name;
  final String? variant;
  final String? uploaded;
  final int? size;
  final bool plainName;

  /// A line under the rest: that the file named is no longer on its page.
  final String? note;
}

/// [YouHaveBox]'s content in the canvas's `.have`: a strip across the card of a mod in the bulk dialog, on the
/// dialog's ground between two rules, with its caps label in a column of its own.
class YouHaveStrip extends StatelessWidget {
  const YouHaveStrip(this.parts, {super.key, required this.label});

  final YouHaveParts parts;

  /// "You have".
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final type = ZenithType.of(context);
    final rule = BorderSide(color: palette.rowDivider);
    final uploaded = parts.uploaded;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: palette.dialog,
        border: Border(top: rule, bottom: rule),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < _narrowRow;
          return Row(
            spacing: 10,
            children: [
              SizedBox(
                width: 76,
                child: Text(label.toUpperCase(), style: type.caps.copyWith(color: palette.text3)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      parts.name,
                      style: parts.plainName
                          ? text.bodySmall?.copyWith(color: palette.text)
                          : type.mono.copyWith(color: palette.text),
                    ),
                    if (parts.variant case final variant?) VariantLine(variant),
                    if (narrow && uploaded != null)
                      Text(uploaded, style: text.bodySmall?.copyWith(color: palette.text2)),
                    if (parts.note case final note?) UpdateHint(note),
                  ],
                ),
              ),
              if (!narrow && uploaded != null) Text(uploaded, style: text.bodySmall?.copyWith(color: palette.text2)),
            ],
          );
        },
      ),
    );
  }
}

/// The file the mod holds now, above the newer ones: name, the author's words, when it was uploaded and its size, in a
/// box on the dialog's own ground.
///
/// [name] is a file name, set in mono, unless [plainName] says it is a sentence ("Marked as current"). A null
/// [variant] draws no line, and an empty one says there is none.
class YouHaveBox extends StatelessWidget {
  const YouHaveBox({
    super.key,
    required this.name,
    this.variant,
    this.uploaded,
    this.size,
    this.plainName = false,
    this.note,
  });

  /// The box for [file], the one the check matched the installed file to.
  YouHaveBox.file({super.key, required GbFile file, this.uploaded})
    : name = fileDisplayName(file),
      variant = fileDisplayDetail(file) ?? '',
      size = file.filesize,
      plainName = false,
      note = null;

  /// The box for what [parts] says the mod holds.
  YouHaveBox.parts(YouHaveParts parts, {super.key})
    : name = parts.name,
      variant = parts.variant,
      uploaded = parts.uploaded,
      size = parts.size,
      plainName = parts.plainName,
      note = parts.note;

  final String name;
  final String? variant;
  final String? uploaded;
  final int? size;
  final bool plainName;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: palette.dialog,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.outline),
      ),
      child: _FileFacts(
        name: Text(
          name,
          style: plainName
              ? Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text)
              : ZenithType.of(context).mono.copyWith(color: palette.text),
        ),
        variant: variant,
        uploaded: uploaded,
        size: size,
        note: note,
      ),
    );
  }
}
