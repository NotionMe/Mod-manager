import '../../models/gamebanana/gamebanana.dart';
import '../../utils/html_to_markdown.dart';
import '../../utils/zzz_characters.dart';
import 'character_skins_tree.dart';

/// What a mod page can contribute to a freshly-installed mod's sidecar.
///
/// The translation **out of** the wire layer: nothing downstream of this touches
/// a `Gb*` object, and every judgement about what the remote data is worth is
/// made here rather than at a save site. Whether any of it is actually written
/// is a separate decision — see `services/metadata_autofill.dart`, which never
/// overwrites something the mod already carries.
///
/// Pure and offline. The one thing it cannot do itself is the images: those are
/// urls, and our `images` array holds paths inside the mod folder, so they have
/// to be fetched. Everything else here is free — it was already in the profile
/// response the detail screen fetched to show the file list.
class RemoteModMetadata {
  const RemoteModMetadata({
    this.description,
    this.author,
    this.tags = const [],
    this.characterId,
    this.characterMember,
    this.imageUrls = const [],
  });

  /// [GbMod.text] converted from HTML to markdown, which is the only form this
  /// app's descriptions come in.
  final String? description;

  /// The submitter's display name.
  final String? author;

  /// Author tags, flattened to `"title: value"` — minus the credit family, see
  /// [_creditTagTitle].
  final List<String> tags;

  /// What this mod is filed under upstream: a roster id, or a built-in category's id for a UI or Misc mod.
  final String? characterId;

  /// The member of [characterId]'s agent the mod is filed under upstream, or null for the whole agent.
  final String? characterMember;

  /// Gallery images to import, cover first, capped at [maxImages].
  final List<Uri> imageUrls;

  /// Whether this page has nothing to contribute.
  ///
  /// True for a page with no description, tags, character or gallery, which
  /// says nothing about whether the mod is *known*: which mod it is was written
  /// by the install itself, into the origin block, and does not pass through
  /// here at all.
  bool get isEmpty =>
      description == null &&
      author == null &&
      tags.isEmpty &&
      characterId == null &&
      imageUrls.isEmpty;

  /// How many gallery images are worth copying into a mod folder.
  ///
  /// Not a guard against an unaffordable download — measured, GameBanana's
  /// "full size" screenshots are already web-compressed at ~115–310 KB each, so
  /// two real galleries of 15 and 26 images came to 2.3 MB and 5.5 MB against a
  /// median mod archive of 21.9 MB. The cap is about what a gallery is *for*: in
  /// a real library the user's own hand-built galleries run 1–7 images (median
  /// 3), and copying a 26-shot marketing gallery into every mod folder is
  /// clutter rather than information. Ten covers the whole gallery for most mods
  /// and truncates the outliers.
  static const int maxImages = 10;

  /// Tag title naming the author's toolchain rather than the mod.
  ///
  /// Dropped because `tags` is *structural* here — it drives the filter chips in
  /// the mods toolbar — so noise in it has a UI cost that a noisy description
  /// does not. It is also not a marginal case: 3 of the 6 distinct tag values
  /// across the captured listings are this family ("Software Used: Blender",
  /// "…: Paint.NET"), so importing them verbatim would fill a real library's
  /// filter bar with facts about Blender.
  static const String _creditTagTitle = 'software used';

  /// The roster id a GameBanana category name stands for, or null.
  ///
  /// The category, not the mod's name or tags. Upstream this is where the author
  /// actually files the mod, picked from a list, and it maps cleanly: all 67
  /// children of Character Skins resolve to a roster id, while none of the 4 root
  /// categories and none of the 22 Bangboo categories falsely match one.
  ///
  /// Only for a name known to be a Character Skins child or a member category under one: a mod's agent goes through
  /// [filingForMod].
  static String? characterIdForCategory(String? name) => storedCharacterId(detectCharacterId(name ?? ''));

  /// The agent and member, or the built-in category, [mod] is filed under, or null.
  ///
  /// The mod's own category is looked up in [tree], which knows every agent's category and every member's. Without
  /// it, the type decides: only a Character Skins mod is an agent's, mapped from its category's name, with no member.
  /// A UI or Other/Misc mod is the app's own UI or Misc, even when its category's name holds an agent's term.
  /// A Bangboo mod, which the app has no category for, and a record that names no type map to nothing and install under
  /// Unassigned.
  static ModFiling? filingForMod(GbMod mod, {required CharacterSkinsTree tree}) {
    if (tree.filingOf(mod.displayCategory?.idRow) case final filing?) return filing;
    final id = switch (mod.typeCategoryId) {
      kCharacterSkinsCategoryId => characterIdForCategory(mod.displayCategory?.name),
      kUiCategoryId => 'cat_ui',
      kMiscCategoryId => 'cat_misc',
      _ => null,
    };
    return id == null ? null : (characterId: id, member: null);
  }

  /// The id of the agent or built-in category [mod] is filed under, or null ([filingForMod]).
  static String? characterIdForMod(GbMod mod, {required CharacterSkinsTree tree}) =>
      filingForMod(mod, tree: tree)?.characterId;

  /// Reads everything useful out of a mod profile.
  ///
  /// Deliberately tolerant: every field is optional upstream, so an absent one
  /// simply contributes nothing rather than blocking the rest. The character and member come from [tree]
  /// ([filingForMod]).
  factory RemoteModMetadata.fromMod(GbMod mod, {required CharacterSkinsTree tree}) {
    final filing = filingForMod(mod, tree: tree);
    final html = mod.text;
    final markdown = html == null ? null : htmlToMarkdown(html);

    final author = mod.submitter?.name?.trim();
    return RemoteModMetadata(
      description: (markdown == null || markdown.isEmpty) ? null : markdown,
      author: (author == null || author.isEmpty) ? null : author,
      tags: [
        for (final tag in mod.tags)
          if (!_isCreditTag(tag)) tag,
      ],
      characterId: filing?.characterId,
      characterMember: filing?.member,
      imageUrls: [
        for (final image in mod.images.take(maxImages))
          // Full size rather than a ladder rung. Measured: 112 of 132 captured
          // gallery images publish only `_sFile` and `_sFile100`, so
          // negotiating a size would shrink nothing but the *cover* — the one
          // image most likely to be opened full-screen from the details panel.
          ?_httpUri(image.fullUrl),
      ],
    );
  }

  /// Whether a flattened tag's *title* half names the credit family.
  ///
  /// A tag with no colon is the whole title, not "no title": [gbTags] emits a
  /// bare title when `_sValue` is missing, so `{"_sTitle": "Software Used"}`
  /// arrives here as `"Software Used"` and has to be caught by the same rule.
  static bool _isCreditTag(String tag) {
    final separator = tag.indexOf(':');
    final title = separator < 0 ? tag : tag.substring(0, separator);
    return title.trim().toLowerCase() == _creditTagTitle;
  }

  /// A parsed absolute http(s) url, or null.
  ///
  /// A [GbImage] with no `_sBaseUrl` yields a bare filename, which parses fine
  /// as a relative [Uri] and would then be fetched as garbage.
  static Uri? _httpUri(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.isAbsolute) return null;
    return (uri.scheme == 'http' || uri.scheme == 'https') ? uri : null;
  }
}
