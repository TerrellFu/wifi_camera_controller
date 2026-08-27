/// Camera-X1 TCP / data-plane endpoints and msg_id constants.
///
/// Shared by the Windows HTTP Bridge and (later) a mobile [CameraTcpClient]
/// implementation. HTTP listen host/port are Bridge-only convenience fields.
class CameraProtocolConfig {
  CameraProtocolConfig._();

  static const String commandIp = '192.168.42.1';
  static const int commandPort = 7878;

  /// Local Camera Bridge HTTP (Flutter Web → Bridge only).
  static const String httpHost = '127.0.0.1';
  static const int httpPort = 8080;

  /// Camera-X1 hosts JPEG / file data on this port (client connects outbound).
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

  /// Heartbeat uses the same msg_id as Window Adjust (`Heart_Beat:<ms>`).
  static const int heartBeatMsgId = 2053;

  /// Interval advertised to the camera (ms). Camera drops session if quieter.
  /// Protocol from device: `Heart_Beat:10000`.
  static const int heartBeatTimeoutMs = 10000;

  /// How often the client sends Heart_Beat (must be < [heartBeatTimeoutMs]).
  static const int heartBeatSendEveryMs = 4000;

  /// E2E / manual retry hint only: wait this long after session loss before
  /// the next Connect. Camera clears the old link ~[heartBeatTimeoutMs] after
  /// the last Heart_Beat. Not enforced inside Bridge Connect.
  static const int afterSessionLostWaitMs = 10000;

  /// FolderList enter/exit AND Settings Menu_Enter / Menu_Exit.
  static const int folderListMsgId = 2055;
  static const int settingsMenuMsgId = 2055;
  static const int getSettingsMsgId = 2049;
  static const int getSettingOptionsMsgId = 2050;
  static const int setSettingMsgId = 2052;
  static const int lsMsgId = 1282;
  static const int fileInfoMsgId = 1026;
  static const int getFileMsgId = 1025;
  static const int downloadFileMsgId = 1285;
  static const int deleteFileMsgId = 1281;
  static const int deleteFolderMsgId = 2056;
  static const int setCameraClockMsgId = 2;
}
