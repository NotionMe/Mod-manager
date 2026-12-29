/// What making a new mod folder of a base with a patch on top came to (`ModManagerService.importPatchOverBase`,
/// `docs/applying-updates.md`, An install makes its folder base first).
library;

import 'space_shortfall.dart';

sealed class PatchOverBaseResult {
  const PatchOverBaseResult();
}

/// The folder [name] was made, base first, the patch over it, and both recorded.
class PatchOverBaseMade extends PatchOverBaseResult {
  const PatchOverBaseMade(this.name);

  final String name;
}

/// A folder of that name came to exist since the name was picked. It is someone else's, so nothing was written and
/// it is left alone.
class PatchOverBaseNameTaken extends PatchOverBaseResult {
  const PatchOverBaseNameTaken();
}

/// The base and the patch would not fit on the library's drive; nothing was written.
class PatchOverBaseNoRoom extends PatchOverBaseResult {
  const PatchOverBaseNoRoom(this.shortfall);

  final SpaceShortfall shortfall;
}

/// The write failed part-way. The folder it made is removed; [leftBehind] says the removal failed too, and the
/// folder is still there. [error] is what failed, for the card's Copy details.
class PatchOverBaseFailed extends PatchOverBaseResult {
  const PatchOverBaseFailed({this.leftBehind = false, this.error});

  final bool leftBehind;
  final String? error;
}
