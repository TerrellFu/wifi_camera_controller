import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_camera_controller/app/app.dart';

void main() {
  testWidgets('Home page shows device and navigation actions',
      (WidgetTester tester) async {
    await tester.pumpWidget(const CameraControllerApp());
    await tester.pumpAndSettle();

    expect(find.text('Camera-X1'), findsWidgets);
    expect(find.text('Video Playback'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Record'), findsOneWidget);
    expect(find.text('Window Adjust'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
  });
}
