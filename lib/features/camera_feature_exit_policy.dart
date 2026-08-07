/// Policy used by [CameraFeatureManager] when leaving a Feature.
enum CameraFeatureExitPolicy {
  /// Wait until the Feature reports a safe camera state (e.g. Record stopped).
  waitForState,

  /// Notify completion / apply, then leave immediately (e.g. Window Adjust).
  notifyAndExit,
}
