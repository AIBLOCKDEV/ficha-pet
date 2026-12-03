import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('Review Focus #5: iOS AppIcon 1024x1024 exists, is 1024x1024, and is opaque RGB (no alpha)', () {
    final iconFile = File(
      'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png',
    );
    expect(iconFile.existsSync(), isTrue);

    final decoded = img.decodePng(iconFile.readAsBytesSync());
    expect(decoded, isNotNull);
    expect(decoded!.width, 1024);
    expect(decoded.height, 1024);
    expect(decoded.hasAlpha, isFalse);
    expect(decoded.numChannels, 3);
  });

  test('iOS Info.plist and PrivacyInfo.xcprivacy declare required store permissions and ATS', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, contains('NSCameraUsageDescription'));
    expect(plist, contains('NSPhotoLibraryUsageDescription'));
    expect(plist, contains('NSPhotoLibraryAddUsageDescription'));
    expect(plist, contains('NSAllowsLocalNetworking'));
    expect(plist, contains('NSLocalNetworkUsageDescription'));
    expect(plist, contains('ITSAppUsesNonExemptEncryption'));
    expect(plist, contains('<string>tel</string>'));

    final privacy = File('ios/Runner/PrivacyInfo.xcprivacy');
    expect(privacy.existsSync(), isTrue);
    expect(
      privacy.readAsStringSync(),
      contains('NSPrivacyAccessedAPICategoryUserDefaults'),
    );

    final pbxproj = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(pbxproj, contains('PrivacyInfo.xcprivacy'));
    expect(pbxproj, contains('com.fichapet.app'));
    expect(pbxproj, contains('DEVELOPMENT_TEAM = DUVV4J8725'));
    expect(
      RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = (14|15)\.0;').hasMatch(pbxproj),
      isTrue,
    );

    final appDelegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(appDelegate, contains('UNUserNotificationCenter.current().delegate'));
  });

  test('Android manifest, gradle, adaptive icons, and network security config are store-hardened', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:allowBackup="false"'));
    expect(manifest, contains('android:fullBackupContent="false"'));
    expect(manifest, contains('ScheduledNotificationBootReceiver'));
    expect(manifest, contains('networkSecurityConfig'));

    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('compileSdk = 37'));
    expect(gradle, contains('minSdk = 24'));
    expect(gradle, contains('ALLOW_DEBUG_SIGNING'));
    expect(gradle, contains('isCoreLibraryDesugaringEnabled = true'));
    expect(gradle, contains('isMinifyEnabled = true'));
    expect(gradle, contains('isShrinkResources = true'));
    expect(gradle, isNot(contains('kotlinOptions')));

    final settingsGradle = File('android/settings.gradle.kts').readAsStringSync();
    expect(settingsGradle, contains('id("com.android.application") version "9.1.0"'));
    expect(settingsGradle, contains('id("org.jetbrains.kotlin.android") version "2.4.0"'));

    final wrapperProps = File('android/gradle/wrapper/gradle-wrapper.properties').readAsStringSync();
    expect(wrapperProps, contains('gradle-9.3.1-all.zip'));

    final gradleProps = File('android/gradle.properties').readAsStringSync();
    expect(gradleProps, contains('android.useAndroidX=true'));
    expect(gradleProps, contains('android.newDsl=false'));
    expect(gradleProps, contains('android.builtInKotlin=false'));
    expect(gradleProps, isNot(contains('enableJetifier')));

    expect(
      File('android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml').existsSync(),
      isTrue,
    );
    expect(
      File('android/app/src/main/res/xml/network_security_config.xml').existsSync(),
      isTrue,
    );
    expect(
      File('android/app/src/debug/res/xml/network_security_config.xml').existsSync(),
      isTrue,
    );
    final proguard = File('android/app/proguard-rules.pro').readAsStringSync();
    expect(proguard, contains('-dontwarn com.google.android.play.core.**'));
  });
}
