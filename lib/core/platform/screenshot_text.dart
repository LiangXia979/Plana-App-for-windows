import 'package:flutter/services.dart';

// Shared Windows OCR worker. Only the bytes of the selected attachment are
// read. The worker never captures the screen or consults the clipboard.
Future<String> recognizeScreenshotText(
  Uint8List bytes, {
  bool smallControls = false,
}) async {
  const channel = MethodChannel('plana/proxy_assist');
  return await channel.invokeMethod<String>(
        smallControls ? 'recognizeControls' : 'recognizeImage',
        {'image': bytes},
      ) ??
      '';
}
