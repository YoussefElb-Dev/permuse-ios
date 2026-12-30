# Permuse for Android

The Android edition includes Chat, Images, Explore, Library, and Providers. Its interface ships in the APK. For chat and image generation, configure an OpenAI-compatible HTTPS provider. The app protects the provider key with Android Keystore.

## Chat photos and offline commands

Open **Explore → Offline tools** to choose an example. It fills an empty Chat draft so you can edit it before tapping **Run**. An existing draft stays intact. Under **Providers**, expand **Name, image model and timeout** for optional settings.

Choose a vision-capable chat model, tap the photo icon, and select up to four still images in the system picker. Review the thumbnail, then send with or without text. The app sends re-encoded JPEGs (up to 2,048 pixels and 1 MB each, 4 MB per request) to the selected provider and keeps them with that turn, so follow-up questions about the photo still reach the model. Providers may keep their own copy. Failed sends keep the draft for review. When `/models` metadata says the selected model has no image input, the app refuses the photo before sending; **Test image input** in Providers checks it end to end with one generated number image.

Replies stream as they arrive and render light Markdown (headings, lists, quotes, code blocks, bold, inline code and https links). Generated prints are stored as private app files rather than in WebView storage.

No account or key is required for `/calc 12 * 4`, `/convert 32 F to C`, `/count some text`, `/dedupe` or `/checklist`. For lists, put one item per line. Tap **Run** to see the result, then **Use result** to replace the command without sending. These tools do not use the attached photo. General chat and image generation still need a provider.

The browser tests also support `PLAYWRIGHT_CHANNEL=chrome` with an installed Chrome. `android/tests/ChatPhotoTest.java` runs on a desktop JDK with `org.json` on the classpath alongside `ChatPhoto.java` and `ChatWire.java`; it verifies the outgoing JPEG bytes and destination binding without a network call. The GitHub workflow's Android job (Ubuntu, Temurin 17) builds the APK. Enable `simulator_tests` on a manual run to include JVM, print storage, browser and lint checks.

Version 1.8 extends the workspace beneath the system bars and clears the navigation pill while typing. Choose Standard, Large or Extra large in the drawer or Providers to adjust chat reading size. Use a message’s **Quote** button to add an editable excerpt to the draft.

In 1.9 the bottom pill sits just above the system navigation area. The composer reserves the pill’s actual height and uses that space for typing when the keyboard opens. To check the web layout without a device, install Python Playwright and its Chromium browser, then run `python -m unittest discover -s android/tests -v` from the repository root. This exercises the bundled interface with simulated native insets; a device is still needed to check its real system UI and keyboard.

With a chat provider and model selected, ask **What’s the weather?**. Allow approximate location while using the app. Permuse obtains current conditions from Open-Meteo and gives them to the selected provider for that answer. You can disable automatic lookups in Explore or Providers.

Install the release APK on Android 8.0 or later. This edition does not include iPhone-only integrations such as Shortcuts and the share extension.

To build from source, install Android SDK Platform 36 and Build Tools 36.0.0, configure your JDK and Android SDK paths, and run Gradle 9.3.1 or newer from the repository root:

    gradle -p android :app:assembleRelease

This workspace already has a working toolchain under %LOCALAPPDATA%\PermuseBuild (JDK 17, Gradle 9.9.4, Android SDK 36), so:

    export JAVA_HOME="$LOCALAPPDATA/PermuseBuild/jdk-17.0.21.1+2"
    export PATH="$JAVA_HOME/bin:$LOCALAPPDATA/PermuseBuild/gradle-9.9.4/bin:$PATH"
    export ANDROID_HOME="$LOCALAPPDATA/PermuseBuild/sdk"
    gradle -p android :app:assembleRelease

Sign the unsigned APK under android/app/build/outputs/apk/release/ using Android Build Tools’ apksigner. Updates to an installed app require the same signing key. A local debug-style key lives at ~/.android/permuse-local.keystore (alias permuse, password permuselocal) for side-loading only: never publish an APK signed with it.
