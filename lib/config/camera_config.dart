/// Shared camera / bridge endpoints for Session communication.
///
/// Change values here instead of scattering literals across the codebase.
class CameraConfig {
  CameraConfig._();

  /// Camera-X1 AP command host.
  static const String commandIp = '192.168.42.1';

  /// Camera-X1 TCP JSON command port.
  static const int commandPort = 7878;

  /// Local Camera Bridge HTTP host (Flutter Web → Bridge).
  static const String bridgeHost = '127.0.0.1';

  /// Local Camera Bridge HTTP port.
  static const int bridgePort = 8080;

  static String get bridgeBaseUrl => 'http://$bridgeHost:$bridgePort';

  /// Device status (msg_id 11). Do not confuse with session probe `/session`.
  static const String deviceStatusPath = '/device-status';

  static const int startSessionMsgId = 257;
  static const int stopSessionMsgId = 258;
  /// Register App client IP + transport for data push (thumbs on :8787).
  static const int setClientInfoMsgId = 261;
  static const int queryStatusMsgId = 11;
  static const int startRecordMsgId = 513;
  static const int stopRecordMsgId = 514;
  static const int windowAdjustMsgId = 2053;
  static const int folderListMsgId = 2055;
  static const int lsMsgId = 1282;
  static const int fileInfoMsgId = 1026;
  static const int getFileMsgId = 1025;
  /// Full media download (Bridge → camera msg_id 1285).
  static const int downloadFileMsgId = 1285;
  /// Delete media file on camera (msg_id 1281; last file also drops empty folder).
  static const int deleteFileMsgId = 1281;
  /// Delete entire date folder on camera (msg_id 2056; not a follow-up after 1281).
  static const int deleteFolderMsgId = 2056;
  /// Set camera clock (msg_id 2, type camera_clock).
  static const int setCameraClockMsgId = 2;

  /// Camera pushes JPEG thumbnails / file data on this port (App outbound).
  static const int thumbnailPort = 8787;
}
