import 'dart:math';

import '../../core/constants.dart';
import '../../models/addon.dart';
import 'addon_catalog.dart';

/// The most files a report names, and the most of each name, so the link stays short enough for every browser.
const _mostFiles = 20;
const _longestName = 80;

/// A new issue about a [version] of the addon [id] that Zenith doesn't support, filled in for the user to send.
///
/// With [noOutlines] it is about the file of the No Outlines setting, and [version] is that file's.
/// For ReShade it is always about the list of the game's UI, since Zenith fixes the version of ReShade itself.
///
/// [files] are what the page lists or what is in the archive.
/// Nothing in it is about the user: no folder on their drive and no name.
Uri addonReportUrl(
  AddonId id, {
  required String? version,
  required List<String> files,
  bool noOutlines = false,
}) {
  final name = addonTitle(id).name;
  final part = switch (id) {
    AddonId.reShade => 'UI list',
    _ when noOutlines => 'No Outlines',
    _ => null,
  };
  final more = files.length - _mostFiles;
  return Uri.parse('${AppConstants.repositoryUrl}/issues/new').replace(
    queryParameters: {
      'title': [name, ?part, ?version, 'isn\'t supported'].join(' '),
      'body': [
        part == null
            ? 'Zenith doesn\'t support this version of the addon yet.'
            : 'Zenith doesn\'t support this version of the addon\'s $part file yet.',
        '',
        'Addon: $name',
        if (part != null) 'File: $part',
        'Version: ${version ?? 'unknown'}',
        'Zenith: ${AppConstants.appVersion}',
        '',
        'Files:',
        for (final file in files.take(_mostFiles))
          '- ${file.substring(0, min(file.length, _longestName))}',
        if (more > 0) '- and $more more',
      ].join('\n'),
    },
  );
}
