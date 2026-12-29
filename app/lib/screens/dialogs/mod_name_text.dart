import '../../l10n/app_localizations.dart';
import '../../services/import_review.dart';

/// Why [name], which breaks the rename rules ([isInvalidModName]), can't be a mod's.
String invalidModNameText(AppLocalizations loc, String name) =>
    loc.t(isRefusedByWindows(name) ? 'mods.dialog.rename_windows' : 'mods.dialog.rename_invalid');
