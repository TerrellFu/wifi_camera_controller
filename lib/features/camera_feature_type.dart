/// How a Feature interacts with the camera over time.
enum CameraFeatureType {
  /// Long-running mode (e.g. Record) — needs confirmed start/stop.
  stateful,

  /// Short adjust transaction (e.g. Window Adjust) — finish without waiting.
  transactional,
}
