// ignore_for_file: type=lint
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

/// Firebase configuration for Upskale Manager.
///
/// **Hand-written, not generated**, and pointed at the same Firebase project as
/// the TipTap customer app (`tiptapdelivery-599ac`). That is not a shortcut: the
/// backend verifies every ID token against **one** project id, so a manager app
/// signing into a different project produces tokens it will reject with 401. Any
/// merchant running their own deployment needs their own project here, and a
/// configuration screen cannot change it — Firebase is initialised before the
/// first frame, long before anyone has typed a URL.
///
/// **Android is `za.co.onln.core`'s own registration** — app id
/// `…:android:c314144cddc2d1a36f17b7`, created in the same project as the
/// customer app. It borrowed the customer app's id until push arrived, which
/// worked for email sign-in (Firebase does not tie that to a package name) and
/// would not have worked for FCM, which does.
///
/// `android/app/google-services.json` now exists alongside this, and both are
/// needed rather than either being redundant. This file configures Firebase
/// from Dart before the first frame; the JSON configures the NATIVE SDK, which
/// is what receives a message while the app is dead — at that point no Dart has
/// run and nothing here has been read.
///
/// **iOS still borrows.** `…:ios:a9bd…` belongs to the customer app and there
/// is no `GoogleService-Info.plist`. Sign-in works; push does not. Register the
/// bundle id and add the plist before shipping an iOS build.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError('Upskale Manager does not target the web.');
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError(
          'Upskale Manager has no Firebase configuration for $defaultTargetPlatform.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyBf220mg_ayuY0dFfLpj2Nzfh3xxJGC_j4',
    appId: '1:650039119766:android:c314144cddc2d1a36f17b7',
    messagingSenderId: '650039119766',
    projectId: 'tiptapdelivery-599ac',
    storageBucket: 'tiptapdelivery-599ac.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyCKfk-aBdU5oeDTsoAMUgeaQOPpd3WN7h4',
    appId: '1:650039119766:ios:a9bd30d1337f55326f17b7',
    messagingSenderId: '650039119766',
    projectId: 'tiptapdelivery-599ac',
    storageBucket: 'tiptapdelivery-599ac.firebasestorage.app',
    iosBundleId: 'za.co.onln.core',
  );
}
