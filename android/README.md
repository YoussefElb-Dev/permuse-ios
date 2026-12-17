# Permuse for Android

The Android edition includes Chat, Images, Explore, Library, and Providers. Its interface ships in the APK. For chat and image generation, configure an OpenAI-compatible HTTPS provider. The app protects the provider key with Android Keystore.

Version 1.8 extends the workspace beneath the system bars and clears the navigation pill while typing. Choose Standard, Large or Extra large in the drawer or Providers to adjust chat reading size. Use a message’s **Quote** button to add an editable excerpt to the draft.

In 1.9 the bottom pill sits just above the system navigation area. The composer reserves the pill’s actual height and uses that space for typing when the keyboard opens. To check the web layout without a device, install Python Playwright and its Chromium browser, then run `python android/tests/test_navigation.py -v` from the repository root. This exercises the bundled interface with simulated native insets; a device is still needed to check its real system UI and keyboard.

With a chat provider and model selected, ask **What’s the weather?**. Allow approximate location while using the app. Permuse obtains current conditions from Open-Meteo and gives them to the selected provider for that answer. You can disable automatic lookups in Explore or Providers.

Install the release APK on Android 8.0 or later. This edition does not include iPhone-only integrations such as Shortcuts and the share extension.

To build from source, install Android SDK Platform 36 and Build Tools 36.0.0, configure your JDK and Android SDK paths, and run Gradle 9.3.1 from the repository root:

    gradle -p android :app:assembleRelease

Sign the unsigned APK under android/app/build/outputs/apk/release/ using Android Build Tools’ apksigner. Updates to an installed app require the same signing key.
