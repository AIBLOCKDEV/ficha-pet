import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return ios;
      case TargetPlatform.windows:
        return web;
      case TargetPlatform.linux:
        throw UnsupportedError(
          'DefaultFirebaseOptions no está configurado para Linux.',
        );
      default:
        throw UnsupportedError(
          'Plataforma no soportada para Firebase.',
        );
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyAOzr1keQCCRElW5p8U_Ty6jYm3xfGiDUk',
    appId: '1:489897081200:web:b0d4a3aa32e58eb82d77b5',
    messagingSenderId: '489897081200',
    projectId: 'ficha-pet-app',
    authDomain: 'ficha-pet-app.firebaseapp.com',
    storageBucket: 'ficha-pet-app.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCAYOaAvrVegoAbga-XrE0A3_-9JLO2Vco',
    appId: '1:489897081200:android:fb7e213b86a67a4f2d77b5',
    messagingSenderId: '489897081200',
    projectId: 'ficha-pet-app',
    storageBucket: 'ficha-pet-app.firebasestorage.app',
  );

  static const String iosGoogleClientId =
      '489897081200-uq9lqvnfluofahi6g0has5lo4g4lnvh9.apps.googleusercontent.com';

  static const String googleServerClientId =
      '489897081200-7t4a4qbipch8vdl6g3ne9pot2ce7p1h2.apps.googleusercontent.com';

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyBkDDdQ8UXGcqfjV3iMHbP-jS0Q-JjtXYY',
    appId: '1:489897081200:ios:07e90b9263cc72c72d77b5',
    messagingSenderId: '489897081200',
    projectId: 'ficha-pet-app',
    storageBucket: 'ficha-pet-app.firebasestorage.app',
    iosBundleId: 'com.fichapet.app',
    iosClientId: iosGoogleClientId,
  );
}
