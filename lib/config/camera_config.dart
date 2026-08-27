import 'package:camera_protocol/camera_protocol_config.dart';

/// Shared camera / bridge endpoints for Session communication.
///
/// Protocol msg_id / camera IP constants live in [CameraProtocolConfig]
/// (`packages/camera_protocol`). This class keeps Flutter-facing aliases and
/// Bridge HTTP URL helpers without importing `dart:io`.
class CameraConfig {
  CameraConfig._();

  /// Camera-X1 AP command host.
  static const String commandIp = CameraProtocolConfig.commandIp;

  /// Camera-X1 TCP JSON command port.
  static const int commandPort = CameraProtocolConfig.commandPort;

  /// Local Camera Bridge HTTP host (Flutter Web → Bridge).
  static const String bridgeHost = CameraProtocolConfig.httpHost;

  /// Local Camera Bridge HTTP port.
  static const int bridgePort = CameraProtocolConfig.httpPort;

  static String get bridgeBaseUrl => 'http://$bridgeHost:$bridgePort';

  /// Device status (msg_id 11). Do not confuse with session probe `/session`.
  static const String deviceStatusPath = '/device-status';

  static const int startSessionMsgId = CameraProtocolConfig.startSessionMsgId;
  static const int stopSessionMsgId = CameraProtocolConfig.stopSessionMsgId;
  static const int setClientInfoMsgId = CameraProtocolConfig.setClientInfoMsgId;
  static const int queryStatusMsgId = CameraProtocolConfig.queryStatusMsgId;
  static const int startRecordMsgId = CameraProtocolConfig.startRecordMsgId;
  static const int stopRecordMsgId = CameraProtocolConfig.stopRecordMsgId;
  static const int windowAdjustMsgId = CameraProtocolConfig.windowAdjustMsgId;
  static const int heartBeatMsgId = CameraProtocolConfig.heartBeatMsgId;
  static const int heartBeatTimeoutMs = CameraProtocolConfig.heartBeatTimeoutMs;
  static const int heartBeatSendEveryMs =
      CameraProtocolConfig.heartBeatSendEveryMs;
  static const int afterSessionLostWaitMs =
      CameraProtocolConfig.afterSessionLostWaitMs;
  static const int folderListMsgId = CameraProtocolConfig.folderListMsgId;
  static const int settingsMenuMsgId = CameraProtocolConfig.settingsMenuMsgId;
  static const int getSettingsMsgId = CameraProtocolConfig.getSettingsMsgId;
  static const int getSettingOptionsMsgId =
      CameraProtocolConfig.getSettingOptionsMsgId;
  static const int setSettingMsgId = CameraProtocolConfig.setSettingMsgId;
  static const int lsMsgId = CameraProtocolConfig.lsMsgId;
  static const int fileInfoMsgId = CameraProtocolConfig.fileInfoMsgId;
  static const int getFileMsgId = CameraProtocolConfig.getFileMsgId;
  static const int downloadFileMsgId = CameraProtocolConfig.downloadFileMsgId;
  static const int deleteFileMsgId = CameraProtocolConfig.deleteFileMsgId;
  static const int deleteFolderMsgId = CameraProtocolConfig.deleteFolderMsgId;
  static const int setCameraClockMsgId =
      CameraProtocolConfig.setCameraClockMsgId;

  /// Camera pushes JPEG thumbnails / file data on this port (App outbound).
  static const int thumbnailPort = CameraProtocolConfig.thumbnailPort;
}
