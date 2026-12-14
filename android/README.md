# Permuse for Android

The Android edition includes Chat, Images, Explore, Library, and Providers. Its interface ships in the APK. For chat and image generation, configure an OpenAI-compatible HTTPS provider. The app protects the provider key with Android Keystore.

With a chat provider and model selected, ask **What’s the weather?**. Allow approximate location while using the app. Permuse obtains current conditions from Open-Meteo and gives them to the selected provider for that answer. You can disable automatic lookups in Explore or Providers.

Install the release APK on Android 8.0 or later. This edition does not include iPhone-only integrations such as Shortcuts and the share extension.

To build from source, install Android SDK Platform 36 and Build Tools 36.0.0, configure your JDK and Android SDK paths, and run Gradle 9.3.1 from the repository root:

    gradle -p android :app:assembleRelease

Sign the unsigned APK under android/app/build/outputs/apk/release/ using Android Build Tools’ apksigner. Updates to an installed app require the same signing key.
