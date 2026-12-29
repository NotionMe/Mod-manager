import '../utils/byte_format.dart';

/// What a write refused for space needed and what its volume had free, in bytes. The words are the caller's.
typedef SpaceShortfall = ({int requiredBytes, int availableBytes});

/// The shortfall when [required] is over [available], or null when it fits or the free space is unknown: only two real numbers refuse a write.
SpaceShortfall? spaceShortfallOf({required int required, required int? available}) =>
    available == null || required <= available ? null : (requiredBytes: required, availableBytes: available);

extension SpaceShortfallWords on SpaceShortfall {
  /// Both figures as a sentence's `{required}` and `{available}`.
  Map<String, String> get params => {'required': formatBytes(requiredBytes), 'available': formatBytes(availableBytes)};
}
