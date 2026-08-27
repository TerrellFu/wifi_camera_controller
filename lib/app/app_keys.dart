import 'package:flutter/widgets.dart';

/// Stable [Key]s for integration tests and automation.
///
/// Keep UI labels free to change; tests should prefer these keys.
class AppKeys {
  AppKeys._();

  static const homeCameraImage = Key('home_camera_image');
  static const homeRecordFeature = Key('home_record_feature');
  static const homePlaybackFeature = Key('home_playback_feature');
  static const homeSettingsFeature = Key('home_settings_feature');
  static const homeConnect = Key('home_connect');
  static const homeConnectionLabel = Key('home_connection_label');
  static const connectPage = Key('connect_page');

  static const settingsPage = Key('settings_page');
  static const settingsBack = Key('settings_back');

  static const recordPage = Key('record_page');
  static const recordBack = Key('record_back');
  static const recordControls = Key('record_controls');
  static const recordEnterSpinner = Key('record_enter_spinner');

  static const playbackPage = Key('playback_page');
  static const playbackBack = Key('playback_back');
  static const playbackSelect = Key('playback_select');
  static const playbackDownloadAction = Key('playback_download_action');
  static const playbackDeleteAction = Key('playback_delete_action');

  static const windowPage = Key('window_page');
  static const windowBack = Key('window_back');
  static const windowControls = Key('window_controls');
  static const windowEnterSpinner = Key('window_enter_spinner');
}
