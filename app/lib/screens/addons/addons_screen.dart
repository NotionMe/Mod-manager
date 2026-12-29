import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/button_working.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_copies.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notification_actions.dart';
import '../../utils/relative_age.dart';
import '../../utils/state_providers.dart';
import '../components/load_failed_notice.dart';
import '../shell/keycap.dart' show placeholderSentence;
import 'addon_adopt_banner.dart';
import 'addon_card.dart';
import 'addon_job_press.dart';

/// The Addons page: a card for each addon, which Zenith installs and sets up itself, and the offer to move the ones that are ordinary mods.
///
/// It owns nothing but what is on screen, since a job goes on after the page is left.
class AddonsScreen extends ConsumerStatefulWidget {
  const AddonsScreen({super.key, this.urlOpener});

  /// Opens Report on GitHub's link. Injected only by tests.
  final NotificationUrlOpener? urlOpener;

  @override
  ConsumerState<AddonsScreen> createState() => _AddonsScreenState();
}

class _AddonsScreenState extends ConsumerState<AddonsScreen> {
  final Map<AddonId, GlobalKey> _cards = {
    for (final id in AddonId.values) id: GlobalKey(),
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // The player may have changed ReShade in the launcher.
      ref.invalidate(reShadeProvider);
      // The first visit of the session reads the pages, and so does the next one after a visit that got no answer.
      // Nobody pressed anything, so a failure isn't said here. The header says that nothing was checked.
      if (ref.read(addonPagesProvider).checkedAt == null) {
        unawaited(ref.read(addonPagesProvider.notifier).refresh());
      }
    });
  }

  /// Brings the card that [openAddon] asked for into view.
  void _scrollToAsked() {
    final asked = ref.read(addonInViewProvider);
    if (asked == null) return;
    // While the library is read there are no cards yet. The build that has them asks again.
    final card = _cards[asked]?.currentContext;
    if (card == null) return;
    unawaited(Scrollable.ensureVisible(card, alignment: 0.5));
    ref.read(addonInViewProvider.notifier).state = null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    if (ref.watch(addonInViewProvider) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToAsked();
      });
    }
    final error = _error();
    return ColoredBox(
      color: palette.ground,
      child: SizedBox.expand(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 20,
            children: [
              const _Header(),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: error,
                )
              else ...[
                if (_copies() case final copies when copies.isNotEmpty)
                  AddonAdoptBanner(copies: copies),
                _Grid(
                  children: [
                    for (final id in AddonId.values)
                      KeyedSubtree(
                        key: _cards[id],
                        child: AddonCard(id: id, urlOpener: widget.urlOpener),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// The copies the banner offers, none without the folders a move needs.
  /// None while one is moved either: the banner would count down under the user's press on all of them.
  List<AddonCopy> _copies() {
    final copies = ref.watch(addonBannerProvider);
    final moving = ref.watch(
      addonWorkProvider.select(
        (work) => work.values.any((work) => work.kind == AddonWorkKind.moving),
      ),
    );
    return moving || !ref.watch(addonFoldersSetProvider) ? const [] : copies;
  }

  /// Shown in place of the cards when the library or the record of the addons can't be read, since no card would be true then.
  Widget? _error() {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final library = ref.watch(libraryProvider);
    if (library.hasError) {
      return LoadFailedNotice(
        title: loc.t('mods.errors.load'),
        message: TextSpan(text: '${library.error}'),
        onRetry: () => ref.invalidate(libraryProvider),
      );
    }
    if (!ref.watch(addonsProvider).hasError) return null;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: LoadFailedNotice(
          title: loc.t('addons.unreadable'),
          message: TextSpan(
            children: placeholderSentence(
              loc.t('loadouts.apply_addons_unreadable_body'),
              {
                'file': TextSpan(
                  text: ref.watch(addonStoreProvider).path,
                  style: ZenithType.of(context).mono
                      .copyWith(color: palette.text2),
                ),
              },
            ),
          ),
          onRetry: () => ref.invalidate(addonsProvider),
        ),
      ),
    );
  }
}

/// The title, when GameBanana was last asked, and Check now.
class _Header extends ConsumerStatefulWidget {
  const _Header();

  @override
  ConsumerState<_Header> createState() => _HeaderState();
}

class _HeaderState extends ConsumerState<_Header> {
  /// Keeps "Checked for updates 2 minutes ago" true while the page is open.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final checkedAt = ref.watch(
      addonPagesProvider.select((pages) => pages.checkedAt),
    );

    return Wrap(
      spacing: 16,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(
              loc.t('navigation.addons'),
              style: text.headlineMedium?.copyWith(
                color: palette.text,
                height: 1.45,
              ),
            ),
            Text(
              loc.t('addons.subtitle'),
              style: text.bodyMedium?.copyWith(color: palette.text2),
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Flexible(
              child: Text(
                checkedAt == null
                    ? loc.t('library.updates.not_checked')
                    : loc.t(
                        'addons.checked',
                        params: {
                          'ago': relativeAgeLabel(
                            loc,
                            checkedAt,
                            DateTime.now(),
                          ),
                        },
                      ),
                style: text.bodySmall?.copyWith(color: palette.text3),
              ),
            ),
            WorkingAction(
              onPressed: AddonJobPress.of(context).checkNow,
              builder: (context, onPressed) => OutlinedButton.icon(
                onPressed: onPressed,
                icon: const WorkingIcon(Icon(Icons.refresh_rounded)),
                label: Text(loc.t('addons.check_now')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The cards in rows of up to three, those in one row equally high.
class _Grid extends StatelessWidget {
  const _Grid({required this.children});

  final List<Widget> children;

  static const double _gap = 16;

  /// Below this a card's longest name and its button no longer fit side by side.
  static const double _narrowest = 264;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = math.max(
        1,
        math.min(3, (constraints.maxWidth + _gap) ~/ (_narrowest + _gap)),
      );
      return Column(
        spacing: _gap,
        children: [
          for (var row = 0; row < children.length; row += columns)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: _gap,
                children: [
                  for (var i = row; i < row + columns; i++)
                    Expanded(
                      child: i < children.length
                          ? children[i]
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
