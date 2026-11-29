/// All private trip snapshots, selections and queued mutations belong to one
/// authenticated GoVia account. Legacy unscoped keys are deliberately untouched.
String tripStorageKey(String owner, String key) => 'trip_v2_${owner.length}_${Uri.encodeComponent(owner)}_$key';

bool isLegacyLocalTripId(String id) => const [
  'mobile-trip-', 'roundtrip-trip-', 'community-trip-', 'car-recording-',
].any(id.startsWith);
