import 'dart:io';

import 'package:image/image.dart' as img;

void main() {
  final logoFile = File('assets/images/logo.png');
  if (!logoFile.existsSync()) {
    stderr.writeln('Missing assets/images/logo.png');
    exit(1);
  }
  final sourceLogo = img.decodePng(logoFile.readAsBytesSync());
  if (sourceLogo == null) {
    stderr.writeln('Failed to decode assets/images/logo.png');
    exit(1);
  }

  // 1. Generate opaque RGB iOS AppIcons (no alpha channel allowed by App Store Connect)
  const iosIcons = <String, int>{
    'Icon-App-20x20@1x.png': 20,
    'Icon-App-20x20@2x.png': 40,
    'Icon-App-20x20@3x.png': 60,
    'Icon-App-29x29@1x.png': 29,
    'Icon-App-29x29@2x.png': 58,
    'Icon-App-29x29@3x.png': 87,
    'Icon-App-40x40@1x.png': 40,
    'Icon-App-40x40@2x.png': 80,
    'Icon-App-40x40@3x.png': 120,
    'Icon-App-60x60@2x.png': 120,
    'Icon-App-60x60@3x.png': 180,
    'Icon-App-76x76@1x.png': 76,
    'Icon-App-76x76@2x.png': 152,
    'Icon-App-83.5x83.5@2x.png': 167,
    'Icon-App-1024x1024@1x.png': 1024,
  };

  final iosIconDir = Directory('ios/Runner/Assets.xcassets/AppIcon.appiconset');
  if (!iosIconDir.existsSync()) {
    iosIconDir.createSync(recursive: true);
  }

  for (final entry in iosIcons.entries) {
    final size = entry.value;
    final canvas = img.Image(width: size, height: size, numChannels: 3);
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));

    final innerSize = (size * 0.80).round().clamp(1, size);
    final resized = img.copyResize(
      sourceLogo,
      width: innerSize,
      height: innerSize,
      interpolation: img.Interpolation.cubic,
    );
    final offset = ((size - innerSize) / 2).round();
    img.compositeImage(canvas, resized, dstX: offset, dstY: offset);

    File('${iosIconDir.path}/${entry.key}')
        .writeAsBytesSync(img.encodePng(canvas));
  }

  // 2. Generate Android legacy mipmap icons + Adaptive Icon foreground/background
  const androidDensities = <String, int>{
    'mipmap-mdpi': 48,
    'mipmap-hdpi': 72,
    'mipmap-xhdpi': 96,
    'mipmap-xxhdpi': 144,
    'mipmap-xxxhdpi': 192,
  };

  for (final entry in androidDensities.entries) {
    final size = entry.value;
    final canvas = img.Image(width: size, height: size, numChannels: 4);
    img.fill(canvas, color: img.ColorRgba8(255, 255, 255, 255));
    final innerSize = (size * 0.78).round().clamp(1, size);
    final resized = img.copyResize(
      sourceLogo,
      width: innerSize,
      height: innerSize,
      interpolation: img.Interpolation.cubic,
    );
    final offset = ((size - innerSize) / 2).round();
    img.compositeImage(canvas, resized, dstX: offset, dstY: offset);
    final dir = Directory('android/app/src/main/res/${entry.key}');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    File('${dir.path}/ic_launcher.png').writeAsBytesSync(img.encodePng(canvas));
  }

  const fgSize = 432;
  final fgCanvas = img.Image(width: fgSize, height: fgSize, numChannels: 4);
  img.fill(fgCanvas, color: img.ColorRgba8(0, 0, 0, 0));
  final fgInner = (fgSize * 0.60).round();
  final fgLogo = img.copyResize(
    sourceLogo,
    width: fgInner,
    height: fgInner,
    interpolation: img.Interpolation.cubic,
  );
  final fgOffset = ((fgSize - fgInner) / 2).round();
  img.compositeImage(fgCanvas, fgLogo, dstX: fgOffset, dstY: fgOffset);

  final drawableDir = Directory('android/app/src/main/res/drawable');
  if (!drawableDir.existsSync()) drawableDir.createSync(recursive: true);
  File('${drawableDir.path}/ic_launcher_foreground.png')
      .writeAsBytesSync(img.encodePng(fgCanvas));

  final valuesDir = Directory('android/app/src/main/res/values');
  if (!valuesDir.existsSync()) valuesDir.createSync(recursive: true);
  File('${valuesDir.path}/ic_launcher_background.xml').writeAsStringSync(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<resources>\n'
    '    <color name="ic_launcher_background">#FFFFFF</color>\n'
    '</resources>\n',
  );

  final anyDpiDir = Directory('android/app/src/main/res/mipmap-anydpi-v26');
  if (!anyDpiDir.existsSync()) anyDpiDir.createSync(recursive: true);
  File('${anyDpiDir.path}/ic_launcher.xml').writeAsStringSync(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background" />\n'
    '    <foreground android:drawable="@drawable/ic_launcher_foreground" />\n'
    '</adaptive-icon>\n',
  );

  stdout.writeln('Generated iOS AppIcons (opaque RGB) and Android Adaptive Icons.');
}
