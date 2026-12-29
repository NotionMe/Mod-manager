import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/loadout.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/zenith_dialog.dart';

/// Asks for a new name for [loadout] and renames it; its set and any Undo kept for it stay as they are.
Future<void> showRenameLoadout(BuildContext context, Loadout loadout) {
  final container = ProviderScope.containerOf(context, listen: false);
  final loc = context.loc;
  final notify = context.notify;
  return showDialog<void>(
    context: context,
    builder: (_) => LoadoutNameDialog(
      title: loc.t('loadouts.rename_title', params: {'loadout': loadout.name}),
      initialName: loadout.name,
      confirmLabel: loc.t('loadouts.rename_confirm'),
      submit: (name) async {
        final result = await container.read(loadoutsProvider.notifier).rename(loadout.id, name);
        reportLoadoutWriteFailure(notify, result, title: loc.t('loadouts.rename_failed_title'), body: loadout.name);
        return result;
      },
    ),
  );
}

/// Asks for a name and stores a copy of [loadout]'s set under it, then shows the copy.
Future<void> showDuplicateLoadout(BuildContext context, Loadout loadout) {
  final container = ProviderScope.containerOf(context, listen: false);
  final loc = context.loc;
  final notify = context.notify;
  return showDialog<void>(
    context: context,
    builder: (_) => LoadoutNameDialog(
      title: loc.t('loadouts.duplicate_title', params: {'loadout': loadout.name}),
      initialName: loc.t('loadouts.duplicate_name', params: {'loadout': loadout.name}),
      confirmLabel: loc.t('loadouts.duplicate_confirm'),
      submit: (name) async {
        final (:result, :id) = await container.read(loadoutsProvider.notifier).duplicate(loadout.id, name);
        reportLoadoutWriteFailure(notify, result, title: loc.t('loadouts.duplicate_failed_title'), body: loadout.name);
        if (id != null) container.read(selectedLoadoutProvider.notifier).state = id;
        return result;
      },
    ),
  );
}

/// Raises an error titled [title] about [body] when [result] is a write that couldn't happen.
/// A refused name is shown under the field instead, and a stale Undo says nothing.
void reportLoadoutWriteFailure(
  NotificationCenter notify,
  LoadoutWriteResult result, {
  required String title,
  required String body,
}) {
  if (result == LoadoutWriteResult.failed || result == LoadoutWriteResult.unreadable) notify.error(title, body: body);
}

/// A window that asks for a loadout's name and runs [submit] with it.
/// A taken name keeps it open with its error under the field; any other answer closes it.
class LoadoutNameDialog extends StatefulWidget {
  const LoadoutNameDialog({
    super.key,
    required this.title,
    required this.initialName,
    required this.confirmLabel,
    required this.submit,
  });

  final String title;
  final String initialName;
  final String confirmLabel;

  /// Writes the name through the app's container and reports a failure itself, so the report doesn't hang on this window.
  final Future<LoadoutWriteResult> Function(String name) submit;

  @override
  State<LoadoutNameDialog> createState() => _LoadoutNameDialogState();
}

/// A window that writes a loadout's name: whether its write runs, and whether the name was refused because another loadout has it.
mixin LoadoutNameWrite<T extends StatefulWidget> on State<T> {
  bool busy = false;
  bool nameTaken = false;

  /// Keeps the window open for another name when [result] refused the name, and answers whether it did.
  bool keptOpenForName(LoadoutWriteResult result) {
    if (result != LoadoutWriteResult.nameTaken && result != LoadoutWriteResult.nameEmpty) return false;
    setState(() {
      busy = false;
      nameTaken = result == LoadoutWriteResult.nameTaken;
    });
    return true;
  }
}

class _LoadoutNameDialogState extends State<LoadoutNameDialog> with LoadoutNameWrite {
  late final TextEditingController _name = TextEditingController(text: widget.initialName)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initialName.length);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _ready => !busy && _name.text.trim().isNotEmpty;

  Future<void> _press() async {
    if (!_ready) return;
    setState(() => busy = true);
    final result = await widget.submit(_name.text);
    if (!mounted || keptOpenForName(result)) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return ZenithDialog.compact(
      width: 440,
      title: widget.title,
      busy: busy,
      onSubmit: _ready ? _press : null,
      body: LoadoutNameField(
        controller: _name,
        taken: nameTaken,
        onChanged: () => setState(() => nameTaken = false),
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: Text(loc.t('mods.dialog.cancel'))),
        FilledButton(onPressed: _ready ? _press : null, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

/// A loadout's name: the field under its label, and the error of a name another loadout has.
class LoadoutNameField extends StatelessWidget {
  const LoadoutNameField({super.key, required this.controller, required this.taken, required this.onChanged});

  final TextEditingController controller;

  /// Whether the last save was refused because another loadout has the name, ignoring case.
  final bool taken;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(
          loc.t('loadouts.name_label'),
          style: Theme.of(context).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.textProse),
        ),
        TextField(
          controller: controller,
          autofocus: true,
          onChanged: (_) => onChanged(),
          decoration: InputDecoration(
            hintText: loc.t('loadouts.name_hint'),
            errorText: taken ? loc.t('loadouts.name_taken') : null,
            errorMaxLines: 2,
          ),
        ),
      ],
    );
  }
}
