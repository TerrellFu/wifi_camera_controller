/// High-level Camera Live Session lifecycle (shared by Record / Window Adjust).
enum CameraLiveState {
  idle,
  starting,
  previewing,
  stopping,
  error,
}
