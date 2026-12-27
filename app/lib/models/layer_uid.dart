import 'dart:math';

final Random _random = Random.secure();

/// A fresh name for one layer of a folder's stack, none of [taken].
///
/// 8 hex characters: unique only within one stack, and short because it is a directory name inside the mod folder and
/// Windows paths have a length limit.
String newLayerUid(Set<String> taken) {
  while (true) {
    final uid = _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    if (!taken.contains(uid)) return uid;
  }
}

/// [stack] with the patches named in [order] put in that order, bottom first, in the places those patches hold now.
///
/// Index 0 is the base and never moves. A patch [order] leaves out keeps its place, and a uid that names no patch, the
/// base's included, is ignored, and so is a repeat. The one rule for the record (`ModOrigin.withPatchOrder`) and the
/// planner (`planReorder`), so the order written and the files moved cannot disagree.
List<T> orderPatches<T>(List<T> stack, String? Function(T layer) uidOf, List<String> order) {
  final byUid = <String, T>{};
  for (final layer in stack.skip(1)) {
    if (uidOf(layer) case final uid?) byUid.putIfAbsent(uid, () => layer);
  }
  final named = <String>[];
  for (final uid in order) {
    if (byUid.containsKey(uid) && !named.contains(uid)) named.add(uid);
  }
  final moving = named.toSet();
  var next = 0;
  return [
    for (var i = 0; i < stack.length; i++)
      if (i > 0 && moving.contains(uidOf(stack[i])) && next < named.length) byUid[named[next++]] as T else stack[i],
  ];
}
