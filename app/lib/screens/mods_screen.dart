import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../core/constants.dart';
import '../core/button_working.dart';
import '../core/palette.dart';
import '../l10n/app_localizations.dart';
import '../models/character_info.dart';
import '../models/mod_download.dart';
import '../services/api_service.dart';
import '../services/archive_service.dart';
import '../services/import_review.dart';
import '../utils/categories.dart' show libraryGroupOf;
import '../utils/member_names.dart';
import '../utils/marketplace_providers.dart' show showBrowseFor;
import '../utils/member_tabs.dart';
import '../utils/notification_actions.dart';
import '../utils/notifications.dart';
import '../utils/state_providers.dart';
import 'components/folder_downloads_summary.dart';
import '../utils/zzz_characters.dart';
import 'components/character_hero.dart';
import 'components/character_list.dart';
import 'components/character_tile.dart';
import 'components/install_result_feedback.dart';
import 'components/load_failed_notice.dart';
import 'components/member_tabs_bar.dart';
import 'components/mod_card_widget.dart';
import 'components/mod_details_panel.dart';
import 'components/mod_thumb.dart';
import 'components/mods_toolbar.dart';
import 'components/mod_switch_press.dart';
import 'components/threshold_draggable.dart';
import 'components/zenith_controls.dart';
import 'all_mods/all_mods_view.dart';
import 'dialogs/delete_mod_dialog.dart';
import 'dialogs/edit_mod/edit_mod_dialog.dart';
import 'dialogs/member_move_flow.dart';
import 'dialogs/make_patch_flow.dart';
import 'dialogs/mod_context_menu.dart';
import 'dialogs/mod_update_dialog.dart';
import 'dialogs/reinstall_flow.dart';
import 'dialogs/remove_patch_flow.dart';
import 'dialogs/resolve_origin_dialog.dart';
import 'dialogs/restore_snapshot_flow.dart';
import 'mod_page/mod_page.dart';
import 'updates/updates_page.dart';

/// The Library: the character view (the character list, the character on screen with their mods, and the details panel for the mod selected among them) or the All mods table,
/// with a mod's page over either (`docs/library-screen.md`).
///
/// Everything another surface needs lives in providers ([selectedCharacterIdProvider], [selectedModIdProvider],
/// the filters), because this page is disposed on every page switch.
class ModsScreen extends ConsumerStatefulWidget {
  const ModsScreen({super.key});

  @override
  ConsumerState<ModsScreen> createState() => _ModsScreenState();
}

class _ModsScreenState extends ConsumerState<ModsScreen> {
  AppLocalizations get loc => context.loc;
  String? errorMessage;

  /// The file window of Add mod is open, which doesn't stop presses on the page.
  bool _pickingArchives = false;

  // Drag & drop state
  bool _isDragging = false;

  /// The tile of an agent with members that files dragged in from the desktop are over.
  MemberTab? _filesOverTile;

  final FocusNode _focusNode = FocusNode();
  final GlobalKey _panelKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_reclaimFocus);
    loadMods();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_reclaimFocus);
    _focusNode.dispose();
    super.dispose();
  }

  /// Takes keyboard focus back when it falls to the page's own route scope, as it does when a click leaves a text field.
  /// Up there the page's own key handler is below it, so Ctrl+V would reach nothing until a Tab brought it back.
  ///
  /// Only that scope. Focus at the root of the app is the window being inactive:
  /// Flutter parks it there and hands it back to the field or dialog that had it when the window returns, which taking it here would prevent.
  /// And not while a dialog or another route is above the page.
  void _reclaimFocus() {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary == _focusNode || primary == FocusManager.instance.rootScope) return;
    if (!_focusNode.ancestors.contains(primary)) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || FocusManager.instance.primaryFocus != primary) return;
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
      _focusNode.requestFocus();
    });
  }

  /// Walks the library folder again. A call during a running walk is not skipped: the rescan waits for that walk and then walks once more, since it may predate the caller's change.
  Future<void> loadMods() async {
    if (errorMessage != null) setState(() => errorMessage = null);

    try {
      // The scan itself belongs to `libraryProvider`, which outlives this screen; everything on it is derived from the library.
      await ref.read(libraryProvider.notifier).rescan();
      final library = ref.read(libraryProvider);
      if (library.hasError) {
        // With the scan's own stack: the error crossed a provider boundary to get here, and a bare `throw` would start the trace at this line —
        // pointing at the screen for a failure that happened on the disk.
        Error.throwWithStackTrace(library.error!, library.stackTrace!);
      }

      // Reported here because the scan is the only thing that runs the backfill.
      if (mounted) await reportBackfillWriteFailures(context, ref);
    } catch (e) {
      if (mounted) setState(() => errorMessage = e.toString());
    }
  }

  /// The library as it stands, to edit a copy of. Null before the first scan has landed, so callers can fall back to a full [loadMods].
  List<ModInfo>? _currentAllMods() {
    final mods = ref.read(libraryProvider).value;
    return mods == null ? null : List<ModInfo>.from(mods);
  }

  /// Publishes an edited library without a disk rescan.
  ///
  /// Backs the targeted handlers (rename/edit/favorite/delete) so a single-mod action costs O(1) instead of an O(N) rescan of every mod.
  void _publish(List<ModInfo> allMods) {
    ref.read(libraryProvider.notifier).put(allMods);
  }

  /// Files [mod] under a row of the character list, and under [member] of an agent with members: what dropping its card on that row does.
  /// A drop on a row of the mod's own agent moves it between that agent's members ([moveMod]); a drop on another row switches nothing off, whatever is on.
  void _onDropOnRow(ModInfo mod, String groupId, String? member) {
    if (libraryGroupOf(mod.characterId) == groupId) {
      unawaited(moveMod(context, ProviderScope.containerOf(context, listen: false), mod, member));
    } else {
      unawaited(_retag(mod, groupId, member: member));
    }
  }

  /// Files [mod] under [groupId], and under [member] when that agent lists it.
  Future<void> _retag(ModInfo mod, String groupId, {String? member}) async {
    final notify = context.notify;
    final failedTitle = loc.t('library.card.retag_failed_title');
    final saving = notify.working(
      loc.t('mods.dialog.saving_tag'),
      body: mod.name,
      characterId: isOtherType(groupId) ? null : groupId,
    );
    // A failure turns the card into the error in place, rather than raising a second card beside it.
    void failed() => saving.update(kind: NotificationKind.error, title: failedTitle, characterId: mod.characterId);
    var ok = false;
    try {
      final moved = await retagMod(
        ProviderScope.containerOf(context, listen: false),
        mod.id,
        groupId == unknownCharacterId ? '' : groupId,
        member: member,
      );
      if (moved) {
        ok = true;
      } else {
        failed();
      }
      await loadMods();
    } catch (e) {
      ok = false;
      failed();
    } finally {
      // The card moves to its new row, which says it worked.
      if (ok) saving.dismiss();
    }
  }

  /// Reflects a completed rename in the UI without a rescan. The folder op and the service's state migration (active link, config keys, keybind cache) already happened;
  /// only the library needs the id/name swap — plus a rewrite of the cached image paths, which are absolute and still point at the old folder (otherwise the thumbnail can't load until a refresh).
  Future<void> _onModRenamed(String oldId, String newName) async {
    final allMods = _currentAllMods();
    final index = allMods?.indexWhere((m) => m.id == oldId) ?? -1;
    final modsPath =
        (await ref.read(modManagerServiceProvider.future)).modsPath;
    if (allMods == null || index == -1 || modsPath == null || !mounted) {
      unawaited(loadMods());
      return;
    }

    // Repoint any path under the old folder (managed gallery images and shipped previews alike) at the new folder; leave anything else untouched.
    final oldFolder = path.join(modsPath, oldId);
    final newFolder = path.join(modsPath, newName);
    String remap(String abs) {
      final rel = path.relative(abs, from: oldFolder);
      return rel.startsWith('..') ? abs : path.join(newFolder, rel);
    }

    final old = allMods[index];
    final newImages = old.images.map(remap).toList();
    // Rename preserves character, keybinds (the .ini is unchanged) and every metadata field; only the identity and image locations change.
    allMods[index] = old.copyWith(
      id: newName,
      name: newName,
      imagePath: newImages.isNotEmpty ? newImages.first : null,
      images: newImages,
    );
    final selected = ref.read(selectedModIdProvider.notifier);
    if (selected.state == oldId) selected.state = newName;
    final page = ref.read(openModPageProvider.notifier);
    if (page.state case final open? when open.modId == oldId) {
      page.state = ModPageRequest(newName, tab: open.tab, pageKey: open.pageKey);
    }
    // The tick moves with the mod, so a new folder taking the old name doesn't come in ticked.
    final ticked = ref.read(allModsSelectionProvider.notifier);
    if (ticked.state.contains(oldId)) ticked.state = {...ticked.state.difference({oldId}), newName};
    _publish(allMods);
  }

  /// Reflects a saved edit in the UI without a rescan. [updated] carries the edited fields (character, description, tags, images) already written to disk;
  /// a character change moves the mod to another row of the list.
  void _onModEdited(ModInfo updated) {
    final allMods = _currentAllMods();
    final index = allMods?.indexWhere((m) => m.id == updated.id) ?? -1;
    if (allMods == null || index == -1) {
      unawaited(loadMods());
      return;
    }
    final existing = allMods[index];
    // The character the user picked, as the scan reads it: "none" stays none rather than a guess from the name.
    final charId = updated.characterId;
    // Rebuild explicitly (not copyWith) so cleared fields — a removed cover or an emptied description — actually reset instead of keeping stale values.
    allMods[index] = ModInfo(
      id: updated.id,
      name: updated.name,
      characterId: charId,
      characterMember: updated.characterMember,
      isActive: existing.isActive,
      imagePath: updated.images.isNotEmpty ? updated.images.first : null,
      description: updated.description,
      author: updated.author,
      tags: updated.tags,
      images: updated.images,
      isFavorite: existing.isFavorite,
      keybinds: existing.keybinds,
      origin: existing.origin,
      uid: existing.uid,
    );
    _publish(allMods);
  }

  /// Removes a deleted mod from the UI without a rescan (its folder and state are already gone).
  void _onModDeleted(String modId) {
    forgetDeletedMod(ProviderScope.containerOf(context, listen: false), modId);
    final allMods = _currentAllMods();
    if (allMods == null) {
      unawaited(loadMods());
      return;
    }
    allMods.removeWhere((m) => m.id == modId);
    _publish(allMods);
  }

  /// Turns [mod] on or off: the switch's press ([pressModSwitch]), its popup over this page, and a failure reloading the page while it is up.
  Future<void> toggleMod(ModInfo mod) {
    final container = ProviderScope.containerOf(context, listen: false);
    return pressModSwitch(
      container,
      context.notify,
      loc,
      mod,
      askOver: context,
      reload: () => mounted ? loadMods() : container.read(libraryProvider.notifier).rescan(),
    );
  }

  /// Whether a bulk action is turning mods on or off, so the switches are greyed out.
  bool get _bulkRunning => ref.watch(allModsBulkRunningProvider);

  Future<void> _toggleFavorite(ModInfo mod) async {
    try {
      final notify = context.notify;
      final failedTitle = loc.t('library.card.favorite_failed_title');
      final configService = await ApiService.getConfigService();
      final saved = mod.isFavorite
          ? await configService.removeFavoriteMod(mod.id)
          : await configService.addFavoriteMod(mod.id);
      // The star still follows the press for this session; what failed is keeping it past a restart.
      if (!saved) notify.error(failedTitle, body: mod.name, characterId: mod.characterId);

      // Targeted update: flip the one mod's favorite flag instead of rescanning.
      final allMods = _currentAllMods();
      final index = allMods?.indexWhere((m) => m.id == mod.id) ?? -1;
      if (allMods != null && index != -1) {
        allMods[index] = allMods[index].copyWith(isFavorite: !mod.isFavorite);
        _publish(allMods);
      } else {
        await loadMods();
      }
    } catch (e) {
      if (mounted) {
        final notify = context.notify;
        final title = loc.t('mods.errors.generic_title');
        notify.error(
          title,
          body: e.toString(),
          characterId: mod.characterId,
          actions: [copyDetailsAction(loc, notify, title: title, body: e.toString())],
        );
      }
    }
  }

  Future<void> _openModFolder(ModInfo mod) async {
    final notify = context.notify;
    try {
      final ok = await ApiService.openModFolder(mod.id);
      if (!mounted || ok) return;
      notify.error(
        loc.t('mods.snackbar.open_folder_failed_title'),
        body: mod.name,
        characterId: mod.characterId,
      );
    } catch (e) {
      if (!mounted) return;
      final title = loc.t('mods.errors.generic_title');
      notify.error(
        title,
        body: e.toString(),
        characterId: mod.characterId,
        actions: [copyDetailsAction(loc, notify, title: title, body: e.toString())],
      );
    }
  }

  /// Opens Edit info and brings the library in line with what it saved.
  /// A rename or a written `.ini` reads the disk again, since the folder or its keys changed; anything else is applied to the list in hand.
  Future<void> _showEditDialog(ModInfo mod, {EditSection section = EditSection.info}) async {
    final result = await showEditModDialog(context, mod, section: section);
    if (result == null || !mounted) return;
    final renamedTo = result.renamedTo;
    if (renamedTo != null) await _onModRenamed(mod.id, renamedTo);
    if (renamedTo != null || result.keysWritten) {
      await loadMods();
    } else {
      _onModEdited(result.updated);
    }
  }

  void _select(ModInfo mod) => ref.read(selectedModIdProvider.notifier).state = mod.id;

  /// Shows [mod]'s page in place of the character view, on [tab]. The mod stays selected, so going back shows it in the details panel.
  void _openPage(ModInfo mod, ModPageTab tab) {
    ref.read(selectedModIdProvider.notifier).state = mod.id;
    ref.read(openModPageProvider.notifier).state = ModPageRequest(mod.id, tab: tab, pageKey: mod.uid ?? mod.id);
  }

  void _closePage() => ref.read(openModPageProvider.notifier).state = null;

  /// Opens the resolve dialog and rescans if it wrote anything — the status badge is drawn from `ModInfo.origin`, which only a scan refreshes.
  Future<void> _resolveOrigin(ModInfo mod) async {
    if (await showResolveOriginDialog(context, mod)) {
      await loadMods();
    }
  }

  /// Opens the update dialog and rescans if it wrote anything — dismissing an update lands in the origin block, which only a scan re-reads.
  ///
  /// The answer waits for a write still running when the dialog closed, which the user may have left this page during, so the library rescans through the app's container once this screen is gone.
  /// An update the dialog put in the queue rescans when the run writes it.
  Future<void> _checkForUpdate(ModInfo mod) async {
    final container = ProviderScope.containerOf(context, listen: false);
    if (!await showModUpdateDialog(context, mod)) return;
    if (mounted) {
      await loadMods();
    } else {
      await container.read(libraryProvider.notifier).rescan();
    }
  }

  /// Asks, then moves the mod to the system trash, with its saved versions when the user says so.
  ///
  /// The count and size are read here rather than in the dialog: it is one `readdir` of the mod's own group, and the question must say how much history the delete can take with it.
  Future<void> _deleteMod(ModInfo mod, {WorkSpan work = noWorkSpan}) async {
    final saved = await ref.read(snapshotServiceProvider).list(mod.uid);
    if (!mounted) return;
    await showDeleteModDialog(
      context,
      mod,
      savedVersions: saved.length,
      savedBytes: saved.fold<int>(0, (sum, snapshot) => sum + snapshot.sizeBytes),
      work: work,
      onDeleted: () => _onModDeleted(mod.id),
    );
  }

  /// Puts the version already installed in the download queue to be written over the folder again. The run rescans once it has written.
  Future<void> _reinstall(ModInfo mod, {WorkSpan work = noWorkSpan}) async {
    await reinstallFlow(context, ref, mod: mod, work: work);
  }

  /// Takes back an ignored update on one of the folder's downloads (`stopIgnoringUpdate`).
  /// Ignoring is in the update dialog, the Update N list and on the Updates page, where the finding is read before it is waved away (update-checks.md §6).
  Future<void> _stopIgnoring(ModInfo mod, ModDownload download) async {
    // The layer itself, not its page: a page can be the folder's base and a patch on it at once.
    final subject = mod.origin?.keyOf(download);
    if (subject == null) return;
    final notify = context.notify;
    final failedTitle = loc.t('library.history.stop_ignoring_failed_title');
    final container = ProviderScope.containerOf(context, listen: false);
    if (!await stopIgnoringUpdate(container, mod: mod, subject: subject)) {
      notify.error(failedTitle, body: mod.name, characterId: mod.characterId);
    }
  }

  /// Takes one patch back out of a folder and rescans, since the card's status badge is drawn from `ModInfo.origin`.
  ///
  /// The name comes from what the session already fetched or the layer saved, falling back to the id: a page fetch on the way into a confirmation would be a request the user did not ask for.
  Future<void> _removePatch(ModInfo mod, ModDownload patch, {WorkSpan work = noWorkSpan}) async {
    final page = ref.read(knownModPagesProvider)[patch.modId];
    // One line, so a patch from its base's own page reads "<page> · <file>".
    final name = layerLine(
      downloadName(context.loc, patch, folderName: mod.name, fetched: page?.name),
      sharedPageFile(mod.origin, patch, page: page),
    );
    // The flow reaches the library itself; this rescan is only for a page still showing.
    if (await removePatchFlow(context, mod: mod, patch: patch, patchName: name, work: work) && mounted) {
      await loadMods();
    }
  }

  /// Opens Make this a patch for… and reads the library again after a write, for a page still showing; the writes reach the library themselves.
  Future<void> _makePatch(ModInfo mod) async {
    if (await makePatchFlow(context, ref, mod: mod) && mounted) await loadMods();
  }

  void _showContextMenu(BuildContext context, ModInfo mod, Offset position) {
    showModContextMenu(
      context,
      mod,
      position,
      ModMenuActions(
        toggle: () => unawaited(toggleMod(mod)),
        toggleFavorite: () => unawaited(_toggleFavorite(mod)),
        edit: () => _showEditDialog(mod),
        openFolder: () => unawaited(_openModFolder(mod)),
        checkForUpdate: () => unawaited(_checkForUpdate(mod)),
        reinstall: () => unawaited(_reinstall(mod)),
        updateTracking: () => unawaited(_resolveOrigin(mod)),
        removePatch: (patch) => unawaited(_removePatch(mod, patch)),
        delete: () => unawaited(_deleteMod(mod)),
        makePatch: () => unawaited(_makePatch(mod)),
      ),
      // Whatever this session already knows. Nothing is fetched for a menu.
      patchNames: {
        for (final entry in ref.read(knownModPagesProvider).entries)
          entry.key: ?entry.value.name,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final destination = ref.watch(destinationProvider);
    final importing = ref.watch(importQueueProvider.select((queue) => queue.isNotEmpty));
    final current = ref.watch(currentCharacterIdProvider);
    final selectedId = ref.watch(selectedModIdProvider);
    // The panel shows a mod of the character on screen; picking another character closes it.
    final selected = ref
        .watch(currentCharacterSkinsProvider)
        .where((m) => m.id == selectedId)
        .firstOrNull;

    // False while a dialog or a menu is over the page.
    final routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final request = ref.watch(openModPageProvider);
    final pageMod = request == null ? null : ref.watch(modsProvider).where((m) => m.id == request.modId).firstOrNull;
    // A mod gone from a scanned library, removed outside the app, takes its page with it.
    if (request != null && pageMod == null && ref.watch(libraryProvider).hasValue) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(openModPageProvider) == request) _closePage();
      });
    }

    final takesDrops = pageMod == null && (routeIsCurrent || importing);

    // An agent with members has its tile row between the header and the filters.
    final agent = characterById(current);
    final hasTabs = agent != null && agent.members.isNotEmpty;

    // **One scroll view for the whole page**: the header and the row of filters scroll away with the mods, so a window at its minimum size still shows some.
    // Fixed above the grid, the two take more than such a window has. An agent's tile row is the exception: it stays at the top, so what each member wears never scrolls away.
    final page = KeyedSubtree(
      key: ValueKey('character_$current'),
      child: DropTarget(
        // Off under a mod's page: the hidden view still has its bounds, and a drop there would import under a character the user can't see.
        // Off under a dialog too, which has drop targets of its own: every enabled target gets every drop.
        // During an import the dialog is most likely its question, and a drop then waits its turn.
        enable: takesDrops,
        onDragEntered: (_) => setState(() => _isDragging = true),
        onDragUpdated: hasTabs ? (details) => _filesOver(details.globalPosition) : null,
        onDragExited: (_) => setState(() {
          _isDragging = false;
          _filesOverTile = null;
        }),
        onDragDone: (details) {
          setState(() {
            _isDragging = false;
            _filesOverTile = null;
          });
          _import(details.files, _dropPlace(details.globalPosition));
        },
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: CharacterHero(
                groupId: current,
                onFindMods: () => _findMods(current, tab: ref.read(currentMemberTabProvider)),
                onAddMod: _pickArchives,
              ),
            ),
            if (hasTabs) _pinnedTabs(MemberTabsBar(agent: agent, filesOver: _filesOverTile)),
            SliverToBoxAdapter(child: ModsToolbar(underTabs: hasTabs)),
            ..._buildGridSlivers(selected, agent: hasTabs ? agent : null),
          ],
        ),
      ),
    );

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: (node, event) {
        // A text field's own Ctrl+V lives higher up, in `WidgetsApp`, so this would see it first: in the note or the filter, the key is the field's paste.
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused?.findAncestorStateOfType<EditableTextState>() != null) return KeyEventResult.ignored;
        // The import files under the character on screen, and a mod's page shows none.
        if (pageMod != null) return KeyEventResult.ignored;
        if (event is KeyDownEvent) {
          final isControlPressed =
              HardwareKeyboard.instance.isControlPressed ||
              HardwareKeyboard.instance.isMetaPressed;
          if (isControlPressed && event.logicalKey == LogicalKeyboardKey.keyV) {
            _handlePasteFromClipboard();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      // The character view stays mounted under a mod's page, so the grid keeps its scroll position and the panel its state; hidden, it is kept out of Tab's reach too.
      child: IndexedStack(
        index: pageMod == null ? 0 : 1,
        sizing: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: pageMod != null,
            child: switch (destination) {
              AppDestination.allMods => _allModsView(enableDrop: takesDrops),
              AppDestination.updates => UpdatesPage(
                onOpenPage: (mod) => _openPage(mod, ModPageTab.overview),
                onShowUpdate: (mod) => unawaited(_checkForUpdate(mod)),
                loadError: _loadError(),
              ),
              _ => _characterView(page, selected),
            },
          ),
          if (pageMod == null)
            const SizedBox.shrink()
          else
            LibraryModPage(
              // Fixed when the page opened, so a rename or a newly assigned uid keeps it on its tab with nothing fetched again.
              key: ValueKey('page_${request!.pageKey}'),
              mod: pageMod,
              initialTab: request.tab,
              onBack: _closePage,
              onToggle: _bulkRunning ? null : () => toggleMod(pageMod),
              onFavoriteToggle: () => _toggleFavorite(pageMod),
              onEdit: () => _showEditDialog(pageMod),
              onEditKeys: () => _showEditDialog(pageMod, section: EditSection.keys),
              onOpenFolder: () => _openModFolder(pageMod),
              onCheckForUpdate: () => unawaited(_checkForUpdate(pageMod)),
              onResolveOrigin: () => unawaited(_resolveOrigin(pageMod)),
              onDelete: (work) => _deleteMod(pageMod, work: work),
              onReinstall: (work) => _reinstall(pageMod, work: work),
              onRestore: (snapshot, work) => restoreSnapshotFlow(context, mod: pageMod, snapshot: snapshot, work: work),
              onTakeOut: (patch, work) => _removePatch(pageMod, patch, work: work),
              onStopIgnoring: (download) => unawaited(_stopIgnoring(pageMod, download)),
            ),
        ],
      ),
    );
  }

  /// Every mod in one table. A drop or paste here works the character out from each mod's name.
  Widget _allModsView({required bool enableDrop}) {
    return DropTarget(
      enable: enableDrop,
      onDragDone: (details) => _import(details.files, _dropPlace(null)),
      child: AllModsView(
        onOpenPage: (mod) => _openPage(mod, ModPageTab.overview),
        onContextMenu: _showContextMenu,
        onShowUpdate: (mod) => unawaited(_checkForUpdate(mod)),
        onResolveOrigin: (mod) => unawaited(_resolveOrigin(mod)),
        loadError: _loadError(),
      ),
    );
  }

  /// The character list, and the character on screen with their mods and the details panel.
  Widget _characterView(Widget page, ModInfo? selected) {
    return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CharacterList(onRetag: _onDropOnRow),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final panel = selected == null
                    ? null
                    : ModDetailsPanel(
                        // A GlobalKey, so the panel keeps its state when it moves between beside and over.
                        key: _panelKey,
                        // Never wider than the page it is drawn over, at the smallest window.
                        width: constraints.maxWidth < ModDetailsPanel.defaultWidth
                            ? constraints.maxWidth
                            : ModDetailsPanel.defaultWidth,
                        mod: selected,
                        onClose: () => ref.read(selectedModIdProvider.notifier).state = null,
                        onOpenPage: (tab) => _openPage(selected, tab),
                        onToggle: _bulkRunning ? null : () => toggleMod(selected),
                        onFavoriteToggle: () => _toggleFavorite(selected),
                        onEdit: () => _showEditDialog(selected),
                        onOpenFolder: () => _openModFolder(selected),
                        onCheckForUpdate: () => unawaited(_checkForUpdate(selected)),
                        onResolveOrigin: () => unawaited(_resolveOrigin(selected)),
                        onDelete: (work) => _deleteMod(selected, work: work),
                      );
                // Beside the mods while there is room for a column of cards next to it; over them otherwise.
                const minGrid = 420.0;
                final beside = panel != null && constraints.maxWidth - ModDetailsPanel.defaultWidth >= minGrid;
                final over = panel != null && !beside;
                // **One tree shape whatever the panel does.** The page stays the first child of the same Stack whether the panel is closed, beside it or over it;
                // a different parent for each would throw the page away on every open and close, taking the grid's scroll position with it.
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: AnimatedSwitcher(duration: const Duration(milliseconds: 180), child: page),
                          ),
                          const Positioned(left: 16, right: 16, bottom: 24, child: _DragHint()),
                          if (over)
                            Positioned(
                              top: 0,
                              right: 0,
                              bottom: 0,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  boxShadow: [BoxShadow(color: ZenithPalette.of(context).overlay, blurRadius: 40)],
                                ),
                                child: panel,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (beside) panel,
                  ],
                );
              },
            ),
          ),
        ],
      );
  }

  /// Why the library didn't load, with Retry, or null when it did. All three views show it in place of their content.
  Widget? _loadError() {
    final library = ref.watch(libraryProvider);
    if (errorMessage == null && !library.hasError) return null;
    return LoadFailedNotice(
      title: loc.t('mods.errors.load'),
      message: TextSpan(text: errorMessage ?? '${library.error}'),
      onRetry: loadMods,
    );
  }

  /// [bar] pinned at the top of the page, with the board's line under it while the page scrolls beneath.
  /// [bar] is the same widget every frame, so only the line rebuilds as the page scrolls.
  Widget _pinnedTabs(Widget bar) => SliverLayoutBuilder(
    builder: (context, constraints) => PinnedHeaderSliver(
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: constraints.scrollOffset > 0 ? ZenithPalette.of(context).divider : Colors.transparent,
            ),
          ),
        ),
        child: bar,
      ),
    ),
  );

  /// The mods under the header and the filter row, as slivers of the page's one scroll view;
  /// or what stands in their place while the library loads, fails to load, or has nothing under the filter.
  ///
  /// For an [agent] with members, the picked tab's mods: on Everything a titled section per group with mods under the filter, the whole agent first;
  /// on the whole agent's tab a note on what its mods change.
  List<Widget> _buildGridSlivers(ModInfo? selected, {CharacterData? agent}) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final library = ref.watch(libraryProvider);

    Widget fill(Widget child) => SliverFillRemaining(
      hasScrollBody: false,
      child: Padding(padding: const EdgeInsets.all(28), child: Center(child: child)),
    );

    if (_loadError() case final error?) return [fill(error)];
    if (!library.hasValue) return [fill(const CircularProgressIndicator())];

    // The picked tab's mods, so a tab with none reads as a character with none rather than as "no results".
    final tabMods = ref.watch(currentTabModsProvider);
    final visible = ref.watch(visibleModsProvider);
    final filtered = ref.watch(modGridFilterProvider) != ModGridFilter.all;
    final dropTarget = _dropTarget(watch: true);
    final tab = agent == null ? null : ref.watch(currentMemberTabProvider);
    final asks = ref.watch(asksFirstProvider);

    if (tabMods.isNotEmpty && visible.isEmpty) {
      return [
        fill(
          Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Text(loc.t('library.grid.no_results'), style: text.bodyMedium?.copyWith(color: palette.text2)),
              OutlinedButton(
                style: smallButtonStyle(context),
                onPressed: () => ref.read(modGridFilterProvider.notifier).state = ModGridFilter.all,
                child: Text(loc.t('library.grid.show_all')),
              ),
            ],
          ),
        ),
      ];
    }

    // The drop tile stays out of a filtered grid, where it would read as one of the results, except on a character or tab with no mods, where it is all there is.
    final showDrop = !filtered || tabMods.isEmpty;
    final drop = showDrop
        ? _DropCard(
            key: const ValueKey('drop'),
            filesUnder: dropTarget,
            tab: tab,
            dragging: _isDragging,
            onTap: _pickArchives,
          )
        : null;
    Widget grid(List<ModInfo> mods, EdgeInsets padding, {Widget? trailing}) =>
        _modGrid(mods, selected: selected, asks: asks, padding: padding, trailing: trailing);

    if (agent != null && tab?.kind == MemberTabKind.everything) {
      final sections = [
        for (final group in [const MemberTab.whole(), for (final m in agent.members) MemberTab.member(m.id)])
          (tab: group, mods: [for (final mod in visible) if (group.shows(mod)) mod]),
      ].where((s) => s.mods.isNotEmpty).toList();
      return [
        for (final (i, section) in sections.indexed) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(28, i == 0 ? 26 : 34, 28, 14),
            sliver: SliverToBoxAdapter(
              child: MemberSectionHead(
                key: ValueKey(('section', section.tab)),
                agent: agent,
                tab: section.tab,
                count: section.mods.length,
                onFindMods: () => _findMods(agent.id, tab: section.tab),
              ),
            ),
          ),
          grid(section.mods, EdgeInsets.fromLTRB(28, 0, 28, drop == null && i == sections.length - 1 ? 96 : 0)),
        ],
        if (drop != null) grid(const [], EdgeInsets.fromLTRB(28, sections.isEmpty ? 20 : 30, 28, 96), trailing: drop),
      ];
    }

    return [
      if (tab?.kind == MemberTabKind.whole)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(28, 18, 28, 0),
          sliver: SliverToBoxAdapter(
            child: Text(
              loc.t('library.members.whole_note', params: {'names': memberNames(loc, agent!)}),
              style: text.bodySmall?.copyWith(color: palette.text3),
            ),
          ),
        ),
      // The board's gaps: 26 under the filters on a member's tab, 20 under the whole tab's note or a character's filters.
      grid(visible, EdgeInsets.fromLTRB(28, tab?.kind == MemberTabKind.member ? 26 : 20, 28, 96), trailing: drop),
    ];
  }

  /// [mods] as a grid of cards, [trailing] after the last.
  Widget _modGrid(
    List<ModInfo> mods, {
    required ModInfo? selected,
    required Set<String> asks,
    required EdgeInsets padding,
    Widget? trailing,
  }) {
    return SliverPadding(
      padding: padding,
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          const gap = 16.0;
          const minCard = 220.0;
          final width = constraints.crossAxisExtent;
          final columns = ((width + gap) / (minCard + gap)).floor().clamp(1, 12);
          final cardWidth = (width - gap * (columns - 1)) / columns;
          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: gap,
              crossAxisSpacing: gap,
              mainAxisExtent: ModCardWidget.extentFor(cardWidth),
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                if (index == mods.length) return trailing!;
                final mod = mods[index];
                return _buildModCard(mod, selected: mod.id == selected?.id, asksFirst: asks.contains(mod.id));
              },
              childCount: mods.length + (trailing == null ? 0 : 1),
              // Finds a card by its folder id when the order changes, so it keeps its state rather than taking over whichever card was at its old position.
              findChildIndexCallback: (key) {
                if (key is! ValueKey<String>) return null;
                final index = mods.indexWhere((m) => 'mod_${m.id}' == key.value);
                return index < 0 ? null : index;
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildModCard(ModInfo mod, {required bool selected, bool asksFirst = false}) {
    final dragged = ref.read(draggedModProvider.notifier);
    return ThresholdDraggable<ModInfo>(
      key: ValueKey('mod_${mod.id}'),
      data: mod,
      // A slip with the mod on it, for dropping on a row of the character list or a member tile.
      feedback: _DragSlip(mod: mod),
      // Hangs just under the pointer, as the board draws it, so it never covers the tile the card is over.
      dragAnchorStrategy: (_, _, _) => const Offset(20, -20),
      // Cleared by the two callbacks that still run when the card is gone by the time the drag ends.
      onDragStarted: () => dragged.state = mod,
      onDragCompleted: () => dragged.state = null,
      onDraggableCanceled: (_, _) => dragged.state = null,
      childWhenDragging: Opacity(
        opacity: AppConstants.dragFeedbackOpacity,
        child: ModCardWidget(mod: mod, dragged: true),
      ),
      child: ModCardWidget(
        mod: mod,
        selected: selected,
        onSelect: () => _select(mod),
        onToggle: _bulkRunning ? null : () => toggleMod(mod),
        onFavoriteToggle: () => _toggleFavorite(mod),
        onMore: (position) => _showContextMenu(context, mod, position),
        onResolveOrigin: () => unawaited(_resolveOrigin(mod)),
        onShowUpdate: () => unawaited(_checkForUpdate(mod)),
        asksFirst: asksFirst,
      ),
    );
  }

  /// The character a drop or paste on this page files new mods under, or null when it is worked out from each mod's name.
  ///
  /// Only a character the user picked by clicking its row: the page shown before they pick one is a fallback, and filing five archives for five agents under it would be the app's guess, not theirs.
  /// Unassigned has no one to file under, and the All mods table and the Updates page no one on screen.
  ///
  /// [watch] for the drop tile, which says which of the two a drop will do and has to follow a pick.
  String? _dropTarget({bool watch = false}) {
    if (ref.read(destinationProvider) != AppDestination.characters) return null;
    final byUser = watch ? ref.watch(characterPickedByUserProvider) : ref.read(characterPickedByUserProvider);
    final picked = watch ? ref.watch(selectedCharacterIdProvider) : ref.read(selectedCharacterIdProvider);
    if (!byUser) return null;
    return picked == null || picked == unknownCharacterId ? null : picked;
  }

  /// Follows files dragged in from the desktop over an agent's tiles, at [position], global.
  void _filesOver(Offset position) {
    final tab = memberTabAt(context, position);
    if (tab != _filesOverTile) setState(() => _filesOverTile = tab);
  }

  /// Where a drop or paste on this page files new mods: the character ([_dropTarget]),
  /// and for an agent with members its page and the tile the files were let go over at [at], else the tab on screen ([guessImport]).
  ///
  /// A tile is the user saying where, as a picked character is, so it files under its agent even on a page the user did not pick.
  /// Everything is a way of looking rather than a place, so files let go over it are a drop anywhere on the page.
  ImportPlace _dropPlace(Offset? at) {
    final current = ref.read(currentCharacterIdProvider);
    if (ref.read(destinationProvider) != AppDestination.characters || membersOf(current).isEmpty) {
      return (character: _dropTarget(), page: null, tab: null);
    }
    final tile = at == null ? null : memberTabAt(context, at);
    if (tile != null && tile.kind != MemberTabKind.everything) return (character: current, page: current, tab: tile);
    return (character: _dropTarget(), page: current, tab: ref.read(currentMemberTabProvider));
  }

  /// Hands [files] to the import above the pages (`ImportHost`), filed by [place].
  void _import(List<XFile> files, ImportPlace place) =>
      ref.read(importQueueProvider.notifier).add((paths: [for (final file in files) file.path], place: place));

  /// Opens Browse on [characterId]'s mods, and on [tab]'s for an agent with members.
  void _findMods(String characterId, {MemberTab? tab}) =>
      unawaited(showBrowseFor(ProviderScope.containerOf(context, listen: false), characterId, tab: tab));

  /// Asks for archives with the desktop's own file window, and imports them as a drop on the page does.
  Future<void> _pickArchives() async {
    if (_pickingArchives) return;
    _pickingArchives = true;
    // Read at the press: the user can leave the page while the file window is open.
    final place = _dropPlace(null);
    final imports = ref.read(importQueueProvider.notifier);
    final List<PlatformFile> picked;
    try {
      picked = await FilePicker.pickFiles(
        dialogTitle: loc.t('library.hero.add_mod'),
        type: FileType.custom,
        allowedExtensions: ArchiveService.archiveExtensions,
      );
    } finally {
      _pickingArchives = false;
    }
    final paths = [
      for (final file in picked)
        ?file.path,
    ];
    if (paths.isEmpty) return;
    imports.add((paths: paths, place: place));
  }

  /// Обробка Ctrl+V для вставки шляхів з буфера обміну
  Future<void> _handlePasteFromClipboard() async {
    // Read at the key press: the user can leave the page while the paths are looked up.
    final place = _dropPlace(null);
    final imports = ref.read(importQueueProvider.notifier);

    try {
      final clipboardData = await Clipboard.getData(Clipboard.kTextPlain);
      if (clipboardData == null ||
          clipboardData.text == null ||
          clipboardData.text!.isEmpty) {
        if (mounted) {
          context.notify.note(
            loc.t('clipboard.empty_title'),
            body: loc.t('clipboard.empty_body'),
          );
        }
        return;
      }

      // Розбиваємо текст на рядки та фільтруємо шляхи
      final paths = clipboardData.text!
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();

      if (paths.isEmpty) {
        if (mounted) {
          context.notify.note(
            loc.t('clipboard.no_paths_title'),
            body: loc.t('clipboard.no_paths_body'),
          );
        }
        return;
      }

      // Folders and archives, the same as a drop takes.
      final validFolders = <String>[];
      for (final filePath in paths) {
        String cleanPath = filePath;
        if (cleanPath.startsWith('file://')) {
          cleanPath = Uri.parse(cleanPath).toFilePath();
        }

        final isFolder = await Directory(cleanPath).exists();
        final isArchive = !isFolder && ArchiveService.isArchiveFile(cleanPath) && await File(cleanPath).exists();
        if (isFolder || isArchive) validFolders.add(cleanPath);
      }

      if (validFolders.isEmpty) {
        if (mounted) {
          context.notify.note(
            loc.t('clipboard.no_valid_title'),
            body: loc.t('clipboard.no_valid_body'),
          );
        }
        return;
      }

      // Імпортуємо папки
      imports.add((paths: validFolders, place: place));
    } catch (e) {
      if (mounted) {
        final notify = context.notify;
        final title = loc.t('mods.snackbar.paste_error_title');
        notify.error(
          title,
          body: e.toString(),
          actions: [copyDetailsAction(loc, notify, title: title, body: e.toString())],
        );
      }
    }
  }
}

/// The last tile of a character's grid: where a dropped folder or archive lands. Pressing it opens the file window.
class _DropCard extends StatelessWidget {
  const _DropCard({
    super.key,
    required this.filesUnder,
    required this.tab,
    required this.dragging,
    required this.onTap,
  });

  /// The character a drop is filed under, or null when it is worked out from the name.
  final String? filesUnder;

  /// The tab on screen of an agent with members, which says where in the agent a drop lands.
  final MemberTab? tab;
  final bool dragging;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final under = filesUnder;
    final members = membersOf(under);
    final hint = under == null
        ? loc.t('library.grid.drop_detects')
        : switch (members.isEmpty ? null : tab?.kind) {
            null => loc.t('library.grid.drop_lands_on', params: {'name': libraryGroupName(under, loc)}),
            MemberTabKind.everything => loc.t('library.members.drop_everything'),
            MemberTabKind.whole => loc.t(
              'library.members.drop_whole',
              params: {'whole': wholeAgentLabel(loc, members.length, inline: true)},
            ),
            MemberTabKind.member => loc.t(
              'library.members.drop_member',
              params: {'name': memberOf(under, tab?.member)?.name ?? ''},
            ),
          };

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        hoverColor: palette.rowHover,
        onTap: onTap,
        child: DashedBox(
          color: dragging ? palette.accent : palette.fieldBorder,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 10,
              children: [
                Icon(Icons.file_upload_outlined, size: 28, color: dragging ? palette.accent : palette.text3),
                Text(
                  loc.t(dragging ? 'library.grid.drop_release' : 'library.grid.drop_title'),
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(color: palette.textProse, fontWeight: FontWeight.w600),
                ),
                // In a grid cell too narrow for its lines, the hint fades out at the cell's foot.
                Flexible(
                  child: Text(
                    hint,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.fade,
                    style: text.bodySmall?.copyWith(color: palette.text3),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What follows the pointer while a card is dragged, the `Members` board's slip:
/// the mod's thumbnail and name, where it is filed now for an agent with members ("from All three"), and the move mark.
class _DragSlip extends StatelessWidget {
  const _DragSlip({required this.mod});

  final ModInfo mod;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final members = membersOf(mod.characterId);
    final from = members.isEmpty
        ? null
        : memberOf(mod.characterId, mod.characterMember)?.name ?? wholeAgentLabel(loc, members.length);
    return Transform.rotate(
      angle: -2 * math.pi / 180,
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          width: 250,
          padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
          decoration: BoxDecoration(
            color: palette.toast.background,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Color.lerp(palette.toast.border, palette.accent, 0.6)!),
            boxShadow: [BoxShadow(color: palette.dialogShadow, offset: const Offset(0, 18), blurRadius: 40)],
          ),
          child: Row(
            spacing: 10,
            children: [
              ModThumb(mod: mod, width: 56, height: 36, radius: 6),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      mod.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(color: palette.toast.foreground, fontWeight: FontWeight.w600),
                    ),
                    if (from != null)
                      Text(
                        loc.t('library.members.drag_from', params: {'who': from}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: palette.text2),
                      ),
                  ],
                ),
              ),
              Icon(Icons.open_with_rounded, size: 16, color: palette.accent),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bar at the foot of the page while a card of an agent with members is dragged, saying where it can go.
class _DragHint extends ConsumerWidget {
  const _DragHint();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dragged = ref.watch(draggedModProvider);
    if (dragged == null || membersOf(ref.watch(currentCharacterIdProvider)).isEmpty) return const SizedBox.shrink();
    final palette = ZenithPalette.of(context);
    return IgnorePointer(
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: palette.toast.background,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.toast.border!),
            boxShadow: [BoxShadow(color: palette.downloadsShadow, offset: const Offset(0, 12), blurRadius: 40)],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Icon(Icons.open_with_rounded, size: 16, color: palette.accent),
              Flexible(
                child: Text(
                  context.loc.t('library.members.drag_hint'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.toast.foreground),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
