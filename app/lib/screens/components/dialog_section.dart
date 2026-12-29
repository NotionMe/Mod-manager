/// The building blocks of the bulk resolution dialog: a headed section and a boxed notice.
///
/// Sizes come from the theme rather than from literals —
/// `bodyMedium` (16) for anything the user is meant to read, `bodySmall` (14) for the line that explains it —
/// and a block of facts always arrives under a heading that says what the block is for.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';

/// A headed group of related facts.
class DialogSection extends StatelessWidget {
  const DialogSection({
    super.key,
    required this.title,
    this.subtitle,
    required this.children,
  });

  final String title;

  /// The line that explains why this section exists. Optional, because some
  /// sections are self-evident — but where it is present it is the difference
  /// between a list and an answer.
  final String? subtitle;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (subtitle case final text?) ...[
          const SizedBox(height: 4),
          Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 10),
        ...children,
      ],
    );
  }
}

/// A boxed aside — something true of the whole operation rather than a fact
/// about one of its parts.
///
/// [emphasis] paints it amber, which is this app's one "read this" colour: the
/// mod card's status slot uses the same literal, deliberately not a scheme
/// colour, so it means the same thing wherever it appears. Reserved for the
/// notices that change what the user should expect to happen, and never used
/// for more than one notice in a view, or it stops being emphasis.
class DialogNotice extends StatelessWidget {
  const DialogNotice({
    super.key,
    required this.icon,
    required this.message,
    this.emphasis = false,
  });

  final IconData icon;
  final String message;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: emphasis
            ? ZenithPalette.of(context).amber.withValues(alpha: 0.10)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
        border: emphasis
            ? Border.all(color: ZenithPalette.of(context).amber.withValues(alpha: 0.55))
            : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 20,
            color: emphasis ? ZenithPalette.of(context).amber : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: emphasis ? scheme.onSurface : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
