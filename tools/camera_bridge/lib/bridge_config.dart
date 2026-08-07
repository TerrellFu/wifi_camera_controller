/// Bridge-side endpoints (keep in sync with app CameraConfig).
class BridgeConfig {
  BridgeConfig._();

  static const String commandIp = '192.168.42.1';
  static const int commandPort = 7878;
  static const String httpHost = '127.0.0.1';
  static const int httpPort = 8080;

  /// Camera-X1 hosts JPEG thumbnail data on this port (App connects outbound).
  static const int thumbnailPort = 8787;

  static const String videosRoot = '/tmp/SD0/VIDEOS/';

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
  /// Full media file download (msg_id 1285) — data on [thumbnailPort] :8787.
  static const int downloadFileMsgId = 1285;
  /// Delete a media file on the camera SD card (last file also drops empty folder).
  static const int deleteFileMsgId = 1281;
  /// Delete an entire date folder under VIDEOS (not a follow-up after 1281).
  static const int deleteFolderMsgId = 2056;
  /// Set camera clock (`type: camera_clock`, msg_id 2).
  static const int setCameraClockMsgId = 2;
}
