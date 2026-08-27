/// Record Feature lifecycle (event-driven — not UI mock RecordManager).
enum RecordState {
  idle,
  starting,
  recording,
  stopping,
  error,
}
