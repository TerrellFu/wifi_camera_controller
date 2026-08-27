/// High-level camera async notification kinds (Feature-facing).
enum CameraEventType {
  recordStarting,
  recordComplete,
  /// Camera operating mode: param `idle` | `prerecording` | `recording` | …
  stateChange,
  /// Battery grade changed: param is level string `"0"`…`"5"`.
  batteryChange,
  /// Session dropped (e.g. missed Heart_Beat ACK). Param is a short reason.
  connectionLost,
  unknown,
}
