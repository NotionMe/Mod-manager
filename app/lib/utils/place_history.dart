import 'package:flutter/foundation.dart';

import 'marketplace_providers.dart' show MarketplaceRoute;
import 'state_providers.dart' show AppDestination, ModPageRequest, isLibraryView;

/// Somewhere in the app the user can go back to: a page of the sidebar, with the mod's page open in the Library or the
/// pages open in Browse.
@immutable
class Place {
  Place(
    this.destination, {
    ModPageRequest? modPage,
    List<MarketplaceRoute> browsePages = const [],
    this.characterId,
    this.characterPicked = false,
  }) : modPage = isLibraryView(destination) ? modPage : null,
       browsePages = destination == AppDestination.browse ? browsePages : const [];

  final AppDestination destination;

  /// The mod's page open in the Library, null anywhere else.
  final ModPageRequest? modPage;

  /// The pages open over Browse's grid, empty anywhere else.
  final List<MarketplaceRoute> browsePages;

  /// The Library's character and whether the user picked it. Another character is not another place, but going back
  /// shows the one that was there.
  final String? characterId;
  final bool characterPicked;

  bool isSameAs(Place other) =>
      destination == other.destination &&
      modPage?.pageKey == other.modPage?.pageKey &&
      listEquals(browsePages, other.browsePages);

  /// Whether this is what closing one or more pages of [other] leaves.
  bool isUnder(Place other) {
    if (destination != other.destination) return false;
    if (destination != AppDestination.browse) return modPage == null && other.modPage != null;
    return browsePages.length < other.browsePages.length &&
        listEquals(browsePages, other.browsePages.sublist(0, browsePages.length));
  }
}

/// The places the user has been, for going back and forward as in a web browser (`docs/navigation.md`).
class PlaceHistory {
  PlaceHistory(Place start) : _places = [start];

  static const int _most = 100;

  final List<Place> _places;
  int _at = 0;

  /// Notes that the app now shows [now].
  void record(Place now) {
    final current = _places[_at];
    if (now.isSameAs(current)) {
      _places[_at] = now;
      return;
    }
    // Closing a page is going back to what was under it, so the next back doesn't open the page again.
    if (now.isUnder(current)) {
      for (var i = _at - 1; i >= 0 && _places[i].destination == now.destination; i--) {
        if (!_places[i].isSameAs(now)) continue;
        _places[i] = now;
        _at = i;
        return;
      }
      // Not somewhere the user came through, so it goes in before the closed page.
      _places.insert(_at, now);
      if (_places.length > _most) _places.removeLast();
      return;
    }
    _places
      ..removeRange(_at + 1, _places.length)
      ..add(now);
    if (_places.length > _most) _places.removeAt(0);
    _at = _places.length - 1;
  }

  /// Moves to the nearest place back, or [forward], that [exists] and isn't the one shown. Null when there is none.
  Place? step({required bool forward, required bool Function(Place place) exists}) {
    final by = forward ? 1 : -1;
    for (var i = _at + by; i >= 0 && i < _places.length; i += by) {
      if (_places[i].isSameAs(_places[_at]) || !exists(_places[i])) continue;
      _at = i;
      return _places[i];
    }
    return null;
  }
}
