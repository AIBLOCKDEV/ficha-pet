# Flutter & plugins R8 keep rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# flutter_local_notifications Gson / ScheduledNotificationDetails
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keepattributes *Annotation*

# Google ML Kit / CameraX (mobile_scanner)
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**

# Flutter Play Core deferred components (unused in single-bundle mobile build)
-dontwarn com.google.android.play.core.**
