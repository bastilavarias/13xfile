import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

void main() {
  final source = img.decodeImage(
    base64Decode(File('assets/emblem.b64').readAsStringSync().trim()),
  );
  if (source == null) throw StateError('Brand asset decoding failed');
  Uint8List png(int size) =>
      img.encodePng(img.copyResize(source, width: size, height: size));
  File('assets/tray.png').writeAsBytesSync(png(32));
  final icon = png(256);
  final header = ByteData(22)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, 1, Endian.little)
    ..setUint16(10, 1, Endian.little)
    ..setUint16(12, 32, Endian.little)
    ..setUint32(14, icon.length, Endian.little)
    ..setUint32(18, 22, Endian.little);
  File(
    'windows/runner/resources/app_icon.ico',
  ).writeAsBytesSync([...header.buffer.asUint8List(), ...icon]);
  File(
    'assets/tray.ico',
  ).writeAsBytesSync([...header.buffer.asUint8List(), ...icon]);
  for (final size in [16, 32, 64, 128, 256, 512, 1024]) {
    File(
      'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_$size.png',
    ).writeAsBytesSync(png(size));
  }
}
