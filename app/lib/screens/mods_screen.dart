import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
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
import '../models/mod_origin_seed.dart';
import '../services/api_service.dart';
import '../services/archive_service.dart';
import '../services/download/download_queue.dart' show UpdateDeclined;
import '../services/import_result.dart';
import '../services/import_review.dart';
import '../services/ingest_origin_builder.dart';
import '../services/log/confirmations.dart';
import '../services/log/logger.dart';
import '../services/mod_manager_service.dart' show ModManagerService;
import '../services/update_apply/mod_activation_port.dart';
import '../services/update_apply/update_applier.dart';
import '../services/patch_scan.dart';
import '../services/variant_folders.dart';
import '../utils/addon_providers.dart';
import '../utils/categories.dart' show libraryGroupOf;
import '../utils/directory_size.dart';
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
import 'components/download_queue_host.dart' show turnOnNewMods;
import 'components/import_failure_message.dart';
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
import 'dialogs/archive_password_dialog.dart';
import 'dialogs/delete_mod_dialog.dart';
import 'dialogs/duplicate_archive_dialog.dart';
import 'dialogs/edit_mod/edit_mod_dialog.dart';
import 'dialogs/import_progress_dialog.dart';
import 'dialogs/import_update_flow.dart';
import 'dialogs/folders_modal.dart';
import 'dialogs/import_review_dialog.dart';
import 'dialogs/import_selection_dialog.dart';
import 'dialogs/member_move_flow.dart';
import 'dialogs/make_patch_flow.dart';
import 'dialogs/mod_context_menu.dart';
import 'dialogs/mod_update_dialog.dart';
import 'dialogs/patch_install_flow.dart';
import 'dialogs/patch_install_prompt.dart' show PatchDestination;
import 'dialogs/reinstall_flow.dart';
import 'dialogs/remove_patch_flow.dart';
import 'dialogs/resolve_origin_dialog.dart';
import 'dialogs/restore_snapshot_flow.dart';
import 'mod_page/mod_page.dart';
import 'updates/updates_page.dart';

final Logger _log = Logger('mods');
final Logger _files = Logger('fileops');

/// What the folders window answered for one mod, and the guess it showed for it.
typedef _AskedInWindow = ({FolderMod mod, ImportGuess? shown});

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

  // One import at a time, from a drop or a paste.
  bool _isOperationInProgress = false;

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
      await _reportBackfillWriteFailures();
    } catch (e) {
      if (mounted) setState(() => errorMessage = e.toString());
    }
  }

  /// Says which mods the scan could not record an identity for.
  ///
  /// Shares the ingest path's wording: the user's loss is the same either way,
  /// and which of our two writers hit the read-only folder is our business.
  Future<void> _reportBackfillWriteFailures() async {
    final service = await ref.read(modManagerServiceProvider.future);
    final failures = service.takeBackfillWriteFailures();
    if (failures.isEmpty || !mounted) return;

    context.notify.warning(
      context.loc.t('mods.snackbar.origin_write_failed_title'),
      body: context.loc.t(
        'mods.snackbar.origin_write_failed_body',
        params: {'mods': failures.join(', ')},
      ),
    );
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
        enable: pageMod == null && routeIsCurrent,
        onDragEntered: (_) => setState(() => _isDragging = true),
        onDragUpdated: hasTabs ? (details) => _filesOver(details.globalPosition) : null,
        onDragExited: (_) => setState(() {
          _isDragging = false;
          _filesOverTile = null;
        }),
        onDragDone: (details) {
          // The drag is over whether the page takes the drop or ignores it, as it does while an import runs.
          setState(() {
            _isDragging = false;
            _filesOverTile = null;
          });
          _importModsFromFolders(details.files, at: details.globalPosition);
        },
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: CharacterHero(
                groupId: current,
                onFindMods: () => _findMods(current, tab: ref.read(currentMemberTabProvider)),
                onAddMod: _showImportDialog,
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
              AppDestination.allMods => _allModsView(enableDrop: pageMod == null && routeIsCurrent),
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
      onDragDone: (details) => _importModsFromFolders(details.files),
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
            onTap: _showImportDialog,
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

  /// Follows files dragged in from the desktop over an agent's tiles, at [position], global. None lights while an import runs, since the page ignores a drop then.
  void _filesOver(Offset position) {
    final tab = _isOperationInProgress ? null : memberTabAt(context, position);
    if (tab != _filesOverTile) setState(() => _filesOverTile = tab);
  }

  /// Where a drop or paste on this page files new mods: the character ([_dropTarget]),
  /// and for an agent with members its page and the tile the files were let go over at [at], else the tab on screen ([guessImport]).
  ///
  /// A tile is the user saying where, as a picked character is, so it files under its agent even on a page the user did not pick.
  /// Everything is a way of looking rather than a place, so files let go over it are a drop anywhere on the page.
  ({String? character, String? page, MemberTab? tab}) _dropPlace(Offset? at) {
    final current = ref.read(currentCharacterIdProvider);
    if (ref.read(destinationProvider) != AppDestination.characters || membersOf(current).isEmpty) {
      return (character: _dropTarget(), page: null, tab: null);
    }
    final tile = at == null ? null : memberTabAt(context, at);
    if (tile != null && tile.kind != MemberTabKind.everything) return (character: current, page: current, tab: tile);
    return (character: _dropTarget(), page: current, tab: ref.read(currentMemberTabProvider));
  }

  /// Imports dropped or pasted folders and archives.
  ///
  /// Dropped on a character the user picked, a new mod is filed under that character:
  /// the user said so by where they dropped it, so it replaces name detection rather than feeding it ([_dropTarget]). Anywhere else, the character is worked out from the name.
  /// For an agent with members, the tile let go over at [at], or the tab on screen, says what it changes ([_dropPlace], [guessImport]).
  Future<void> _importModsFromFolders(List<XFile> files, {Offset? at}) async {
    if (_isOperationInProgress) return;
    final container = ProviderScope.containerOf(context, listen: false);
    // Captured, so the Working cards below end even if the page is gone by then.
    final notify = context.notify;
    final loc = this.loc;
    NotificationHandle? unpacking;
    NotificationHandle? applying;
    // The bases fetched for new-mod answers, ended in the `finally` if a return comes before their write.
    var bases = PatchBasesFetched.none;

    final droppedOn = _dropPlace(at);
    setState(() {
      _isOperationInProgress = true;
      _isDragging = false;
      _filesOverTile = null;
    });

    // Показуємо діалог з прогресом
    bool dialogShown = false;

    try {
      // Збираємо папки і архіви
      final folderPaths = <String>[];
      final archivesToExtract = <XFile>[];
      final successfullyExtractedArchives = <String>[];
      final tempFoldersToCleanup = <String>[];

      // Deletes the temp extract dirs (zzz_archive_extract_*), the whole of each, for an archive whose mods came out a level down as `Mods/<mod>` too.
      // Every archive is unpacked before the first duplicate question, so each return after the unpacking has temp dirs to clean up, a declined duplicate's included.
      Future<void> cleanupTempFolders() => ArchiveService.deleteExtraction(tempFoldersToCleanup);

      // Extracted-folder path -> originating archive base name, used as an extra character-detection hint (the character is often in the archive name).
      final detectionHints = <String, String>{};
      // Extracted-folder path -> the archive it came out of, for the review's source line.
      final archiveOf = <String, XFile>{};
      // Same shape and the same reason: one drop can mix folders from several archives with folders dragged in directly, so provenance is per-folder.
      final originSeeds = <String, ModOriginSeed>{};
      // Extracted-folder path -> the folder its shader files came from, for the picker.
      final shaderSources = <String, String>{};

      // An archive is kept for another try when a folder of it became no mod.
      void keepArchivesOf(Iterable<String> folders) {
        for (final folder in folders) {
          successfullyExtractedArchives.remove(archiveOf[folder]?.path);
        }
      }

      // Set when an archive was recognised as one already in the library and the user chose not to install it again.
      // Distinguishes "you declined" from "there was nothing here" once the folder list comes out empty.
      var declinedDuplicate = false;
      // The same for an archive whose password the user did not give.
      var declinedPassword = false;
      // The same for an item answered Don't install in the folders question.
      var declinedFolders = false;
      // Each dropped item's folders: a dragged folder, or what an archive unpacked to. Each item is asked about on its own, so one item's answer never decides another's.
      final dropped = <({XFile? archive, List<String> folders})>[];

      for (final file in files) {
        // Перевіряємо чи це архів
        if (ArchiveService.isArchiveFile(file.path)) {
          archivesToExtract.add(file);
        } else {
          // Перевіряємо чи це папка
          final dir = Directory(file.path);
          if (await dir.exists()) {
            dropped.add((archive: null, folders: [file.path]));
            originSeeds[file.path] = ModOriginSeed.importedFolder;
          }
        }
      }

      // Розархівуємо архіви
      if (archivesToExtract.isNotEmpty) {
        // One line for the batch. The archive service logs each extraction with its own name and result, so a line per file here would say the same thing twice.
        _log.info('extracting dropped archives',
            fields: {'archives': archivesToExtract.length});

        // **Every archive is listed before any is unpacked**, and the locked ones ask for their password one at a time.
        // A dismissed dialog ends that archive's import, since there is no row to come back to. Each listing goes on to its unpack, which then does not list the archive again.
        final passwords = <String, String>{};
        final listings = <String, ArchiveListing>{};
        for (final archiveFile in [...archivesToExtract]) {
          final file = File(archiveFile.path);
          if (!await file.exists()) continue;
          final listing = listings[archiveFile.path] = await ArchiveService.listArchive(file);
          if (!listing.needsPassword) continue;
          if (!mounted) return;
          final answer = await showArchivePasswordDialog(context, modName: archiveFile.name, offerModPage: false);
          if (answer is PasswordGiven) {
            passwords[archiveFile.path] = answer.password;
          } else {
            logConfirmation('import.password', accepted: false, subject: archiveFile.name, dismissed: answer == null);
            archivesToExtract.remove(archiveFile);
            declinedPassword = true;
          }
        }

        // **Every archive is unpacked before any is asked about**, so the card for the wait is down before the duplicate question opens rather than over it.
        // None when every archive's password was declined.
        final total = archivesToExtract.length;
        if (total > 0) {
          unpacking = notify.working(
            loc.plural('mods.import_working.unpacking', total, params: {'count': '$total'}),
            body: subjectList(loc, [for (final archive in archivesToExtract) archive.name]),
            progress: total == 1 ? null : 0,
          );
        }
        final extracted = <(XFile, ArchiveExtractionResult)>[];
        for (var i = 0; i < total; i++) {
          final archiveFile = archivesToExtract[i];
          final file = File(archiveFile.path);

          if (!await file.exists()) {
            _log.warning('dropped file is gone',
                fields: {'path': archiveFile.path});
          } else {
            final listing = listings[archiveFile.path];
            var result = await ArchiveService.extractArchive(
              archiveFile: file,
              password: passwords[archiveFile.path],
              listing: listing,
            );
            // A password that did not open it asks again, and the archive is kept for the next try.
            while (result.failure == ExtractFailure.wrongPassword ||
                (result.failure == ExtractFailure.passwordRequired && passwords[archiveFile.path] == null)) {
              if (!mounted) break;
              final answer = await showArchivePasswordDialog(
                context,
                modName: archiveFile.name,
                failed: result.failure == ExtractFailure.wrongPassword,
                offerModPage: false,
              );
              if (answer is! PasswordGiven) break;
              passwords[archiveFile.path] = answer.password;
              result = await ArchiveService.extractArchive(archiveFile: file, password: answer.password, listing: listing);
            }
            if (result.failure == ExtractFailure.wrongPassword || result.failure == ExtractFailure.passwordRequired) {
              logConfirmation('import.password', accepted: false, subject: archiveFile.name);
              declinedPassword = true;
            } else if (result.success && result.extractedFolders != null) {
              // Registered for cleanup whatever the duplicate question answers: the folders exist from here.
              tempFoldersToCleanup.addAll(result.extractedFolders!);
              extracted.add((archiveFile, result));
            } else {
              final title = loc.t('mods.snackbar.import_error_title');
              final body = '${archiveFile.name}: ${result.error}';
              final actions = [copyDetailsAction(loc, notify, title: title, body: body)];
              // One archive's card is about that archive, so it becomes the error; several keep going.
              final card = total == 1 ? unpacking : null;
              if (card != null) {
                card.update(kind: NotificationKind.error, title: title, body: body, actions: actions);
                unpacking = null;
              } else {
                notify.error(title, body: body, actions: actions);
              }
            }
          }
          if (total > 1) unpacking?.update(progress: (i + 1) / total);
        }
        unpacking?.dismiss();
        unpacking = null;

        for (final (archiveFile, result) in extracted) {
          // Per archive, not per drop: one drop can mix several archives, and recognising one of them as a duplicate says nothing about the rest.
          // Declining drops this archive's folders and leaves the others alone; its temp dir is cleaned up with the others below.
          if (!mounted) {
            await cleanupTempFolders();
            return;
          }
          if (!await confirmArchiveNotDuplicate(
            context,
            ref,
            result.archiveMd5,
          )) {
            declinedDuplicate = true;
            continue;
          }
          dropped.add((archive: archiveFile, folders: result.extractedFolders!));
          shaderSources.addAll(result.shaderSources);
          final archiveBaseName = path.basenameWithoutExtension(
            archiveFile.path,
          );
          for (final folder in result.extractedFolders!) {
            detectionHints[folder] = archiveBaseName;
            archiveOf[folder] = archiveFile;
            originSeeds[folder] = ModOriginSeed.importedArchive(
              archiveMd5: result.archiveMd5,
            );
          }
          // The archive service already logged the result with the folder count and how long it took.
        }
      }

      // **The folders question, per dropped item**, and only for one that holds more than one mod: an archive that unpacked to several folders, or a folder of variants.
      // Shared with the marketplace auto-install via resolveImportSelection. Don't install leaves that item out, and closing the window ends the whole drop.
      //
      // The items where the user picked One mod: the folders to put together, and the name typed for the mod.
      final combined = <({List<String> folders, String name})>[];
      // What the folders window said, by the folder of each mod, a One mod's by its first folder.
      final asked = <String, _AskedInWindow>{};
      // Read before the questions, which guess each mod's character, and before the patch question, which needs the library on disk to offer a destination in it.
      final modManagerService = await ref.read(modManagerServiceProvider.future);
      // The name a folder's mod starts with in the review, where it differs from the folder's own name: a folder of variants installed whole takes the name typed under One mod.
      final defaultNames = <String, String>{};
      // Which dropped item each folder came from, so only mods from the same archive are recorded as siblings.
      final itemOf = <String, String>{};
      for (final item in dropped) {
        var folders = item.folders;
        String? pack;
        if (folders.length == 1) {
          if (await variantFoldersOf(folders.single) case final variants?) {
            pack = folders.single;
            for (final variant in variants) {
              detectionHints[variant] = detectionHints[pack] ?? path.basename(pack);
              if (item.archive case final archive?) archiveOf[variant] = archive;
              originSeeds[variant] = originSeeds[pack]!;
            }
            folders = variants;
          }
        }
        if (!mounted) {
          await cleanupTempFolders();
          return;
        }
        final combinedDefault = item.archive == null
            ? path.basename(item.folders.single)
            : path.basenameWithoutExtension(item.archive!.path);
        // What the window showed for each mod, by folder, null for the One mod.
        final shown = <String?, ImportGuess>{};
        final answer = await resolveImportSelection(
          context,
          folders,
          defaultCombinedName: combinedDefault,
          shaderSources: shaderSources,
          archiveName: item.archive?.name,
          filingOf: (folder) {
            final guessed = shown[folder] ??= _guessImport(
              modManagerService,
              folder == null ? combinedDefault : path.basename(folder),
              detectionHints[folder ?? folders.first],
              droppedOn,
            );
            return (character: guessed.character, member: guessed.member?.member, memberOpen: guessed.member == null);
          },
        );
        if (answer == null) {
          await cleanupTempFolders();
          return;
        }
        final plan = answer.given;
        if (plan == null) {
          declinedFolders = true;
          continue;
        }
        if (item.archive case final archive?) successfullyExtractedArchives.add(archive.path);
        final key = item.archive?.path ?? item.folders.single;
        if (pack != null && plan.combine && plan.folders.length == folders.length) {
          // Every variant ticked with One mod: install their whole folder, so the files beside the variants come too.
          folderPaths.add(pack);
          itemOf[pack] = key;
          if (plan.combinedName != path.basename(pack)) defaultNames[pack] = plan.combinedName;
          if (plan.oneMod case final mod?) asked[pack] = (mod: mod, shown: shown[null]);
        } else if (plan.combine) {
          combined.add((folders: plan.folders, name: plan.combinedName));
          if (plan.oneMod case final mod?) asked[plan.folders.first] = (mod: mod, shown: shown[null]);
        } else {
          folderPaths.addAll(plan.folders);
          defaultNames.addAll(plan.names);
          for (final folder in plan.folders) {
            itemOf[folder] = key;
            if (plan.modOf(folder) case final mod?) asked[folder] = (mod: mod, shown: shown[folder]);
          }
        }
      }

      if (folderPaths.isEmpty && combined.isEmpty) {
        await cleanupTempFolders();
        // Nothing to say when the user just declined every duplicate, password or folders question — they were asked and answered.
        // "No mod folders found" would be a different claim entirely, and a false one.
        if (mounted && !declinedDuplicate && !declinedPassword && !declinedFolders) {
          context.notify.note(
            loc.t('mods.snackbar.import_no_folders_title'),
            body: loc.t('mods.snackbar.import_no_folders_body'),
          );
        }
        return;
      }

      if (!mounted) {
        await cleanupTempFolders();
        return;
      }
      final modsPath = modManagerService.modsPath;

      // **The review, before anything is copied** (`docs/importing-mods.md` §2): each mod's name and character as they will be, and what to do about one the library already has. Shown for every drop.
      if (!mounted) {
        await cleanupTempFolders();
        return;
      }
      final writing = ref.read(modWritesInProgressProvider);
      final items = await _importItems(
        folders: folderPaths,
        combined: combined,
        names: defaultNames,
        asked: asked,
        archiveOf: archiveOf,
        detectionHints: detectionHints,
        droppedOn: droppedOn,
        service: modManagerService,
      );
      if (!mounted) {
        await cleanupTempFolders();
        return;
      }
      final library = ref.read(modsProvider);
      final addons = {for (final mod in ref.read(addonModsProvider).values) mod.id};
      final patches = modsPath == null ? const <String>{} : await _patchesNamedLike(items, library, modsPath);
      if (!mounted) {
        await cleanupTempFolders();
        return;
      }
      final review = await showImportReviewDialog(
        context,
        items: items,
        library: [
          for (final mod in library)
            ExistingMod.of(
              mod,
              busy: writing.contains(mod.id),
              isPatch: patches.contains(mod.id),
              isAddon: addons.contains(mod.id),
            ),
        ],
      );
      if (review == null) {
        logConfirmation('import.review', accepted: false, subject: items.map((item) => item.name).join(', '));
        await cleanupTempFolders();
        return;
      }
      logConfirmation(
        'import.review',
        accepted: true,
        subject: items.map((item) => item.name).join(', '),
        fields: {
          'mods': review.rows.length,
          'updates': review.rows.where((row) => row.updates).length,
          'addons_left_out': review.leftOut.length,
        },
      );
      // Nothing is made of these, so their archives stay on the disk.
      for (final row in review.leftOut) {
        keepArchivesOf(row.item.sources);
      }
      final updateRows = [for (final row in review.rows) if (row.updates) row];
      final newRows = [for (final row in review.rows) if (!row.updates) row];
      // What each new mod is called and filed under, by the folder it comes from: the review's answers reach the copy and the patch question through these.
      final reviewedNames = <String, String>{};
      // The names as the review shows them, by final name: a patch is recorded under its own, without the number its folder takes beside a mod of that name.
      final shownNames = {for (final row in newRows) row.finalName: row.item.name.trim()};
      final reviewedCharacters = <String, String>{};
      final reviewedMembers = <String, String?>{};
      final targetNames = <String, String>{};
      // The One mod mods, with the name and character the review gave them.
      final reviewedCombined = <({List<String> folders, String name, String? character, String? member})>[];
      for (final row in newRows) {
        if (row.item.kind == ImportSourceKind.combined) {
          reviewedCombined.add((
            folders: row.item.sources,
            name: row.finalName,
            character: row.character,
            member: row.member?.member,
          ));
          continue;
        }
        final folder = row.item.sources.single;
        reviewedNames[folder] = row.finalName;
        reviewedCharacters[folder] = row.character!;
        reviewedMembers[folder] = row.member?.member;
        if (row.finalName != path.basename(folder)) targetNames[folder] = row.finalName;
      }
      folderPaths
        ..clear()
        ..addAll([
          for (final row in newRows)
            if (row.item.kind != ImportSourceKind.combined) ...row.item.sources,
        ]);
      // Every mod the copy is about to create, in the shape it will create them.
      final creating = [
        ...plannedMods(
          ImportPlan(folders: folderPaths, combine: false, combinedName: ''),
          folderPaths,
          names: reviewedNames,
        ),
        for (final mod in reviewedCombined)
          ...plannedMods(ImportPlan(folders: mod.folders, combine: true, combinedName: mod.name), mod.folders),
      ];

      // **The patch question, before anything is copied.** The same prompt the marketplace install raises, so a patch dragged in gets the same offer:
      // a folder of its own — saying which mod it patches — or straight into the mod it patches.
      //
      // No `patchModId` on this path: a folder off a disk has no mod page, so the write into an existing mod records the patch by the name it was dropped as and the files it placed, with no page.
      // Nothing else about the two flows differs.
      PatchInstallDecision? patchDecision;
      PatchFiling? filing;
      if (modsPath != null && creating.isNotEmpty) {
        if (!mounted) {
          await cleanupTempFolders();
          return;
        }
        // **Each named base is fetched and checked before the Importing window**, and one that can't take its patch reopens the patch window with the reason, nothing copied.
        var previous = const <String, PatchDestination>{};
        // The character and member the review gave each mod. It reads a copy of the One mod list, because a patch installed over its base is taken off that list below but still needs its character afterwards.
        final combinedFiling = List.of(reviewedCombined);
        filing = (planned) {
          if (combinedFiling.where((mod) => mod.name == planned).firstOrNull case final mod?) {
            return (character: mod.character, member: mod.member);
          }
          final folder = reviewedNames.entries.where((entry) => entry.value == planned).map((entry) => entry.key).firstOrNull ??
              folderPaths.where((folder) => path.basename(folder) == planned).firstOrNull;
          return (character: reviewedCharacters[folder], member: reviewedMembers[folder]);
        };
        var refusals = const <String, PatchRefused>{};
        while (true) {
          if (!mounted) {
            await cleanupTempFolders();
            return;
          }
          patchDecision = await decidePatchInstall(
            context,
            plan: ImportPlan(folders: folderPaths, combine: false, combinedName: ''),
            mods: creating,
            folders: folderPaths,
            modsPath: modsPath,
            names: reviewedNames,
            previous: previous,
            refusals: refusals,
          );
          // Only this prompt can offer "don't install it at all", and only here,
          // where nothing has been written yet.
          if (patchDecision == null || !mounted) {
            await cleanupTempFolders();
            return;
          }
          final decided = patchDecision;
          final fetched = await fetchPatchBases(
            context,
            ref,
            decision: decided,
            modsPath: modsPath,
            filing: filing,
          );
          if (fetched case PatchBasesRefused(:final refused)) {
            previous = decided.destinations;
            refusals = refused;
            continue;
          }
          bases = fetched as PatchBasesFetched;
          break;
        }
        // A folder going into an existing mod creates no new mod folder, so it leaves the import entirely and is written afterwards; a patch nobody could be asked about is left out and named.
        leavePatchesOutOfDrop(loc, notify, patchDecision, folderPaths, names: reviewedNames);
        final decided = patchDecision;
        reviewedCombined.removeWhere(
          (mod) => decided.notAsked.contains(mod.name) || decided.overBase.containsKey(mod.name),
        );
      }
      final overBaseCount = bases.fetched.length;

      // Whether a name is an addon's is read again right before the copy, as a busy mod is before its update.
      final leftOutLate = <ImportRow>[];
      for (final row in rowsNowAddons(container, newRows)) {
        final before = folderPaths.length + reviewedCombined.length;
        folderPaths.removeWhere(row.item.sources.contains);
        reviewedCombined.removeWhere((mod) => mod.name == row.finalName);
        // A patch going into a library mod makes nothing of that name, so it goes on.
        if (folderPaths.length + reviewedCombined.length == before) continue;
        leftOutLate.add(row);
        keepArchivesOf(row.item.sources);
        final lines = addonLeftOutLines(loc, row.existing?.id ?? row.finalName);
        notify.error(lines.title, body: lines.body);
      }

      // Every mod the write touches, the updated ones included.
      final expectedCount = folderPaths.length + reviewedCombined.length + updateRows.length + overBaseCount;

      if (mounted) {
        dialogShown = true;
        showImportProgressDialog(context, count: expectedCount);
      }

      // One copy for the mods made of one folder each, and one per mod put together with One mod. None when every folder went into a mod that already exists:
      // `importMods` with nothing answers "no mods imported", which the guard below reads as a duplicate — a failure report for an install that is going fine.
      final copies = <({List<String> folders, ImportResult result})>[
        if (folderPaths.isNotEmpty)
          (
            folders: List.of(folderPaths),
            result: await modManagerService.importMods(
              folderPaths,
              detectionHints: detectionHints,
              originSeeds: originSeeds,
              knownCharacters: {for (final folder in folderPaths) folder: reviewedCharacters[folder]!},
              knownMembers: {for (final folder in folderPaths) folder: reviewedMembers[folder]},
              targetNames: targetNames,
              itemOf: itemOf,
            ),
          ),
        for (final mod in reviewedCombined)
          (
            folders: mod.folders,
            result: await modManagerService.importCombinedMod(
              mod.folders,
              mod.name,
              detectionHint: detectionHints[mod.folders.first],
              // Merging folders from different sources yields a mod that is only partly from any one archive,
              // so combineSeeds drops to the least-trusted answer rather than claiming a hash that would imply the whole folder matches a published file.
              origin: IngestOriginBuilder.combineSeeds(mod.folders.map((folder) => originSeeds[folder])),
              knownCharacter: mod.character,
              knownMember: mod.member,
            ),
          ),
      ];
      final importResults = [for (final copy in copies) copy.result];
      // An archive whose copy failed stays on the disk, even when the drop's other mods installed.
      for (final copy in copies) {
        if (copy.result.failure == null) continue;
        keepArchivesOf(copy.folders);
      }

      // **Update it**, inside the same blocking card: each is a snapshot and a rewrite of a folder in the library.
      final updates = await updateFromDropped(
        container: container,
        loc: loc,
        service: modManagerService,
        modsPath: modsPath,
        context: mounted ? context : null,
        rows: updateRows,
        originSeeds: originSeeds,
      );

      // **The new folders made base first**, after the new mods and the Update it rows and before the writes into library mods.
      // A dropped folder has no page, so its patch layer is what its seed knows, the archive's md5 for one unpacked from an archive, named after what it was dropped as.
      final decided = patchDecision;
      final overBase = decided == null
          ? const PatchBaseWrites()
          : await writePatchesOverBases(
              loc,
              modManagerService,
              decision: decided,
              bases: bases,
              patchLayer: (planned) {
                final sources = decided.overBase[planned]?.sources.keys ?? const <String>[];
                final layer = IngestOriginBuilder.combineSeeds(sources.map((folder) => originSeeds[folder])).layer();
                return layer.copyWith(name: layer.name ?? shownNames[planned] ?? planned);
              },
              filing: filing,
              container: container,
            );
      bases = PatchBasesFetched.none;

      if (mounted && dialogShown) {
        Navigator.of(context).pop();
        dialogShown = false;
      }

      final importedMods = [for (final result in importResults) ...result.imported, ...overBase.made];
      if (mounted) {
        // A base the user ended says nothing, and one whose fetch failed said so in its own card.
        showNotificationLines(context, overBase.lines);
      }
      if (mounted && updates.failures.isNotEmpty) showNotificationLines(context, updates.failures);

      // A refusal says what it was, beside whatever the updates and the drop's other copies came to. Only a genuine "you already have these" carries no failure.
      for (final result in importResults) {
        if (result.failure case final failure? when mounted && result.imported.isEmpty && overBase.made.isEmpty) {
          final lines = importFailureMessage(
            loc,
            failure,
            shortfall: result.shortfall,
            container: container,
          );
          notify.error(lines.title, body: lines.body, actions: lines.actions);
        }
      }

      // Nothing imported *and* nothing to write into an existing mod. With a patch write pending this is an install going fine, not a duplicate.
      if (importedMods.isEmpty && updates.updated.isEmpty && (patchDecision?.writes.isEmpty ?? true)) {
        // Очищаємо тимчасові папки якщо імпорт не вдався
        if (tempFoldersToCleanup.isNotEmpty) {
          _files.debug('cleaning up after a failed import',
              fields: {'folders': tempFoldersToCleanup.length});
          await cleanupTempFolders();
        }
        // One that failed may have changed its mod's folder all the same.
        if (updateRows.isNotEmpty) await loadMods();

        // A row set to Update it was reported by its own card, whatever came of it, and a patch left out by its own;
        // a new mod made base first that did not come is not a mod the library already had.
        if (mounted &&
            updateRows.isEmpty &&
            leftOutLate.isEmpty &&
            importResults.every((result) => result.failure == null) &&
            (patchDecision?.notAsked.isEmpty ?? true) &&
            (patchDecision?.newMods.isEmpty ?? true)) {
          context.notify.note(
            loc.t('mods.snackbar.import_duplicates_title'),
            body: loc.t('mods.snackbar.import_duplicates_body'),
          );
        }
        return;
      }

      // Перезавантажуємо список модів
      await loadMods();

      // A rewritten folder looks the same on the grid as it did, so its success is said.
      if (updates.updated.isNotEmpty && mounted) {
        final count = updates.updated.length;
        context.notify.done(
          loc.plural('mods.import.updated', count, params: {'count': '$count'}),
          body: subjectList(loc, updates.updated),
        );
      }

      // The folders nothing was made of, whose archives stay for another try.
      final notInstalled = <String>{
        ...updates.failedFolders,
        ...?patchDecision?.notAskedFolders,
        if (patchDecision != null)
          for (final MapEntry(key: planned, value: mod) in patchDecision.overBase.entries)
            if (!overBase.made.contains(planned)) ...mod.sources.keys,
      };

      // **The writes into library mods, now the new folders exist.** They are update-shaped — deactivate, snapshot, place, reactivate.
      // Shared with the marketplace install, so the two cannot do different things with the same answer.
      if (patchDecision != null && modsPath != null) {
        final targets = [for (final write in patchDecision.writes.values) write.into];
        if (targets.isNotEmpty) {
          applying = notify.working(
            targets.length == 1
                ? loc.t('mods.import_working.applying_patch_title')
                : loc.plural('mods.import_working.applying_patch_many', targets.length,
                    params: {'count': '${targets.length}'}),
            body: subjectList(loc, [for (final target in targets) target.modName]),
            characterId: targets.length == 1 ? targets.single.characterId : null,
          );
        }
        final lines = await applyPatchInstall(
          loc,
          notify,
          decision: patchDecision,
          layerNames: shownNames,
          importedMods: importedMods,
          modsPath: modsPath,
          applier: UpdateApplier(
            snapshots: ref.read(snapshotServiceProvider),
            activation: ModManagerActivationPort(modManagerService, leaveOff: (m) => leftOffAfterWrite(container, m)),
          ),
          amend: modManagerService.updateModOrigin,
          onPatched: modManagerService.invalidateKeybinds,
          onPatchedInto: (modId) => forgetUpdateCheck(container, modId),
          onFailed: notInstalled.add,
          restore: (broken) => restoreBrokenAction(container, loc, notify, broken),
          whileWriting: (modId, write) => whileWritingMod(container, modId, write, kind: ModWriteKind.patchInstall),
        );
        // One write's own line comes first (`patchInstallLines`), and the card becomes it below the rest.
        final card = applying;
        applying = null;
        if (card != null && targets.length == 1) {
          if (mounted) showNotificationLines(context, lines.skip(1));
          final result = lines.first;
          card.update(
            kind: result.kind,
            title: result.title,
            body: result.body,
            characterId: result.characterId,
            actions: result.actions,
            repeat: result.repeat,
          );
        } else {
          card?.dismiss();
          if (mounted) showNotificationLines(context, lines);
        }
        // The library was read before these writes, so the patched mods' files and keys are read again.
        if (mounted) await ref.read(libraryProvider.notifier).rescan();
      }

      // **Turn on after import**, for the mods this import created and not for the ones it updated, which are put back as they were.
      if (review.turnOn && importedMods.isNotEmpty && mounted) {
        final turned = await turnOnNewMods(context, importedMods, ask: true);
        if (turned.failed.isNotEmpty && mounted) {
          context.notify.warning(loc.t('marketplace.turn_on_failed_title'), body: turned.failed.join(', '));
        }
      }

      // Reported once, here: nothing re-attempts an origin write, because it happens at ingest and never during a scan.
      // Without this the mod would just be silently untracked for updates with no explanation.
      final originFailures = modManagerService.takeOriginWriteFailures();
      if (originFailures.isNotEmpty && mounted) {
        context.notify.warning(
          loc.t('mods.snackbar.origin_write_failed_title'),
          body: loc.t(
            'mods.snackbar.origin_write_failed_body',
            params: {'mods': originFailures.join(', ')},
          ),
        );
      }

      keepArchivesOf(notInstalled);

      // Видаляємо успішно імпортовані архіви
      if (successfullyExtractedArchives.isNotEmpty) {
        _files.debug('deleting consumed archives',
            fields: {'archives': successfullyExtractedArchives.length});
        for (final archivePath in successfullyExtractedArchives) {
          await ArchiveService.deleteArchive(File(archivePath));
        }
      }

      // Очищаємо тимчасові папки після успішного імпорту
      if (tempFoldersToCleanup.isNotEmpty) {
        _files.debug('cleaning up after an import',
            fields: {'folders': tempFoldersToCleanup.length});
        await cleanupTempFolders();
      }

      // Nothing new to report: every folder went into a mod that already exists, and the change is not visible as a card.
      // The "patch applied" notification is the report for that, and a dialog announcing "0 mods imported" over it is worse than no dialog.
      if (mounted && importedMods.isNotEmpty) {
        // Показуємо детальне повідомлення про успіх
        final palette = ZenithPalette.of(context);
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: Row(
              children: [
                Icon(Icons.check_circle, color: palette.accent, size: 28),
                const SizedBox(width: 8),
                Expanded(child: Text(loc.t('mods.snackbar.import_success_title'))),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  loc.plural(
                    'mods.import.success',
                    importedMods.length,
                    params: {'count': importedMods.length.toString()},
                  ),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  loc.t('mods.dialog.import_ready'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text2),
                ),
              ],
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: Text(loc.t('mods.dialog.great')),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      // Закриваємо діалог прогресу якщо він відкритий
      if (mounted && dialogShown) {
        Navigator.of(context).pop();
      }

      if (mounted) {
        final title = loc.t('mods.snackbar.import_error_title');
        notify.error(
          title,
          body: '$e',
          actions: [copyDetailsAction(loc, notify, title: title, body: '$e')],
        );
      }
    } finally {
      unpacking?.dismiss();
      applying?.dismiss();
      for (final base in bases.fetched.values) {
        await base.end(const UpdateDeclined());
      }
      if (mounted) {
        setState(() {
          _isOperationInProgress = false;
        });
      }
    }
  }

  ImportGuess _guessImport(
    ModManagerService service,
    String name,
    String? hint,
    ({String? character, String? page, MemberTab? tab}) droppedOn,
  ) => guessImport(
    service.guessCharacter(name, hint: hint),
    droppedOn: droppedOn.character,
    page: droppedOn.page,
    tab: droppedOn.tab,
  );

  /// The review's rows: one per mod the import will create, with the name and character the app would give it.
  ///
  /// The character is the one [asked] in the folders window, else the one the user dropped on, else the guess from the names, else none, and the review asks.
  /// What a mod of an agent with members changes comes from the window, else the tile or tab it was dropped on, else the names ([guessImport]).
  ///
  /// Each of [folders] becomes a mod of its own, named after the folder unless [names] gives another name. Each entry of [combined] becomes one mod holding its folders.
  Future<List<ImportItem>> _importItems({
    required List<String> folders,
    required List<({List<String> folders, String name})> combined,
    required Map<String, String> names,
    required Map<String, _AskedInWindow> asked,
    required Map<String, XFile> archiveOf,
    required Map<String, String> detectionHints,
    required ({String? character, String? page, MemberTab? tab}) droppedOn,
    required ModManagerService service,
  }) async {
    // What the window showed stands, renamed or not; where it showed no character, the typed name is guessed from.
    ImportItem filed(ImportItem item, _AskedInWindow? answer, String? hint) {
      final seen = answer?.shown;
      final guessed = seen?.character != null ? seen! : _guessImport(service, item.name, hint, droppedOn);
      final picked = answer != null && answer.mod.picked ? answer.mod : null;
      return ImportItem(
        id: item.id,
        sources: item.sources,
        label: item.label,
        kind: item.kind,
        name: item.name,
        bytes: item.bytes,
        guessedCharacter: guessed.character,
        guessedMember: guessed.member,
        memberTerm: guessed.memberTerm,
        pickedCharacter: picked?.character,
        pickedMember: picked == null ? null : (member: picked.member),
        isPatch: item.isPatch,
      );
    }

    Future<int?> sizeOf(String folder) async {
      final size = await measureDirectory(folder);
      return size.complete ? size.bytes : null;
    }

    // The folders are measured together, since every row waits for the slowest.
    final allFolders = [...folders, for (final mod in combined) ...mod.folders];
    final measured = await Future.wait([for (final folder in allFolders) sizeOf(folder)]);
    final sizeOfFolder = {for (var i = 0; i < allFolders.length; i++) allFolders[i]: measured[i]};

    // By each row's id, which is unique where two dropped folders can share a name.
    final patches = (await scanPlannedMods([
      for (final folder in folders) PlannedMod(name: folder, sources: {folder: ''}),
      for (final mod in combined)
        PlannedMod(
          name: 'combined:${mod.folders.first}',
          sources: {for (final folder in mod.folders) folder: path.basename(folder)},
        ),
    ])).patchShaped;

    final combinedItems = <ImportItem>[];
    for (final mod in combined) {
      int? total = 0;
      for (final folder in mod.folders) {
        final bytes = sizeOfFolder[folder];
        total = bytes == null || total == null ? null : total + bytes;
      }
      combinedItems.add(
        filed(
          ImportItem(
            id: 'combined:${mod.folders.first}',
            sources: mod.folders,
            label: mod.name,
            kind: ImportSourceKind.combined,
            name: mod.name,
            bytes: total,
            isPatch: patches.contains('combined:${mod.folders.first}'),
          ),
          asked[mod.folders.first],
          detectionHints[mod.folders.first],
        ),
      );
    }

    final foldersPerArchive = <String, int>{};
    for (final folder in folders) {
      final archive = archiveOf[folder];
      if (archive != null) foldersPerArchive.update(archive.path, (n) => n + 1, ifAbsent: () => 1);
    }
    final items = <ImportItem>[];
    for (var i = 0; i < folders.length; i++) {
      final folder = folders[i];
      final folderName = path.basename(folder);
      final name = names[folder] ?? folderName;
      final archive = archiveOf[folder];
      final alone = archive != null && foldersPerArchive[archive.path] == 1;
      items.add(
        filed(
          ImportItem(
            id: folder,
            sources: [folder],
            label: archive == null ? folderName : (alone ? archive.name : '${archive.name}/$folderName'),
            kind: archive == null ? ImportSourceKind.folder : ImportSourceKind.archive,
            name: name,
            bytes: sizeOfFolder[folder],
            isPatch: patches.contains(folder),
          ),
          asked[folder],
          detectionHints[folder],
        ),
      );
    }
    return [...items, ...combinedItems];
  }

  /// The mods of [library] that are a patch with nothing under it, read from their folders; only those with the name of a patch among [items], since only a patch asks.
  Future<Set<String>> _patchesNamedLike(List<ImportItem> items, List<ModInfo> library, String modsPath) async {
    final names = {for (final item in items) if (item.isPatch) item.name.trim().toLowerCase()};
    final scan = await scanPlannedMods([
      for (final mod in library)
        if (names.contains(mod.id.toLowerCase())) PlannedMod(name: mod.id, sources: {path.join(modsPath, mod.id): ''}),
    ]);
    return scan.patchShaped;
  }

  /// Opens Browse on [characterId]'s mods, and on [tab]'s for an agent with members.
  void _findMods(String characterId, {MemberTab? tab}) =>
      unawaited(showBrowseFor(ProviderScope.containerOf(context, listen: false), characterId, tab: tab));

  /// Explains how to add a mod: drop or paste a folder or an archive onto the page.
  Future<void> _showImportDialog() async {
    if (_isOperationInProgress) return;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.t('mods.dialog.add_mods_title')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Text(
              loc.t('mods.dialog.add_mods_description'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            Text(
              loc.t('mods.dialog.hint'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: ZenithPalette.of(context).text2,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(loc.t('mods.dialog.got_it')),
          ),
        ],
      ),
    );
  }

  /// Обробка Ctrl+V для вставки шляхів з буфера обміну
  Future<void> _handlePasteFromClipboard() async {
    if (_isOperationInProgress) return;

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
      final validFolders = <XFile>[];
      for (final filePath in paths) {
        String cleanPath = filePath;
        if (cleanPath.startsWith('file://')) {
          cleanPath = Uri.parse(cleanPath).toFilePath();
        }

        final isFolder = await Directory(cleanPath).exists();
        final isArchive = !isFolder && ArchiveService.isArchiveFile(cleanPath) && await File(cleanPath).exists();
        if (isFolder || isArchive) validFolders.add(XFile(cleanPath));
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
      await _importModsFromFolders(validFolders);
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

/// The last tile of a character's grid: where a dropped folder or archive lands. Pressing it says how to add one.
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
