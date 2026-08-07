/// Media-plane stream lifecycle (independent of camera control session).
enum VideoStreamState {
  idle,
  connecting,
  buffering,
  playing,
  stopped,
  error,
}
