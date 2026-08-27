/// Window Adjust direction wire names for Camera-X1 `msg_id` 2053.
enum AdjustDirection {
  left('Left'),
  right('Right'),
  up('Up'),
  down('Down');

  const AdjustDirection(this.wireName);

  /// Value after `Adjust:` / `Adjust_Continuous:` (e.g. `Left`).
  final String wireName;

  String get stepParam => 'Adjust:$wireName';

  String get continuousParam => 'Adjust_Continuous:$wireName';
}
