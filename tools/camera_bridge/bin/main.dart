import 'package:camera_bridge/camera_bridge_server.dart';

Future<void> main(List<String> args) async {
  final server = CameraBridgeServer();
  await server.start();
}
