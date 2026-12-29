import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Generate app icon assets', (tester) async {
    Future<void> saveIcon(String path, int size) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final scale = size / 1024;
      canvas.scale(scale);

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 0, 1024, 1024),
          const Radius.circular(200),
        ),
        Paint()..color = const Color(0xFF120E15),
      );

      final red = Paint()..color = const Color(0xFFD93846);
      final plate = Paint()..color = const Color(0xFFE5636C);
      Path polygon(List<Offset> points) => Path()..addPolygon(points, true);
      canvas
        ..drawPath(polygon(const [
          Offset(303, 280), Offset(368, 280), Offset(308, 730), Offset(243, 730),
        ]), red)
        ..drawPath(polygon(const [
          Offset(483, 280), Offset(548, 280), Offset(488, 730), Offset(423, 730),
        ]), red)
        ..drawPath(polygon(const [
          Offset(663, 280), Offset(728, 280), Offset(668, 730), Offset(603, 730),
        ]), red)
        ..drawPath(polygon(const [
          Offset(611, 672), Offset(823, 672), Offset(815, 730), Offset(603, 730),
        ]), red)
        ..drawPath(polygon(const [Offset(231, 462), Offset(242, 462), Offset(226, 580), Offset(215, 580)]), plate)
        ..drawPath(polygon(const [Offset(244, 462), Offset(255, 462), Offset(239, 580), Offset(228, 580)]), plate)
        ..drawPath(polygon(const [Offset(257, 462), Offset(268, 462), Offset(252, 580), Offset(241, 580)]), plate)
        ..drawPath(polygon(const [Offset(531, 462), Offset(542, 462), Offset(526, 580), Offset(515, 580)]), plate)
        ..drawPath(polygon(const [Offset(544, 462), Offset(555, 462), Offset(539, 580), Offset(528, 580)]), plate)
        ..drawPath(polygon(const [Offset(557, 462), Offset(568, 462), Offset(552, 580), Offset(541, 580)]), plate)
        ..drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(203, 507, 380, 28), const Radius.circular(14),
          ),
          Paint()..color = const Color(0xFFF4EDE8),
        );

      final image = await recorder.endRecording().toImage(size, size);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(png!.buffer.asUint8List());
    }

    await tester.runAsync(() async {
      await saveIcon('assets/app_icon.png', 1024);
      await saveIcon('web/icons/Icon-512.png', 512);
      await saveIcon('web/icons/Icon-192.png', 192);
      await saveIcon('web/icons/Icon-maskable-512.png', 512);
      await saveIcon('web/icons/Icon-maskable-192.png', 192);
      await saveIcon('web/favicon.png', 32);
      await saveIcon('android/app/src/main/res/mipmap-mdpi/ic_launcher.png', 48);
      await saveIcon('android/app/src/main/res/mipmap-hdpi/ic_launcher.png', 72);
      await saveIcon('android/app/src/main/res/mipmap-xhdpi/ic_launcher.png', 96);
      await saveIcon('android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png', 144);
      await saveIcon('android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png', 192);
    });
  });
}
