# Permuse for iPhone

Permuse is a SwiftUI chat client for iOS 17 or later. It connects directly to the OpenAI-compatible provider you choose. No Permuse account is required. To build an unsigned IPA on GitHub, follow [Build and download with GitHub Actions](SIDeloading.md#build-and-download-with-github-actions).

## Start a conversation

1. In **Providers**, select **NVIDIA NIM** or **Custom provider**. Enter a display name, the provider's HTTPS API root (for example, `https://integrate.api.nvidia.com/v1`) and its bearer key if required, then tap **Save**. Leave endpoint suffixes such as `/models` off the root URL.
2. Select **Choose or enter model**, then pick a chat model or enter its exact ID. Permuse can discover models through `GET /models`, but discovery never chooses one for you. A successful refresh clears a missing catalog choice for new chats unless you also saved it as a manual ID. Existing conversations keep their provider and model.
3. In **Chat**, check the provider and model above the composer. Send text, images alone, or text with images. The first send pins that conversation to the displayed route. Use a new conversation to change routes. Reopen saved threads from **Library**.

### Attach images from Photos or Files

Tap **Add photo** and select **Choose from Photos** or **Choose from Files**. You can attach up to **4 images per message**. Permuse creates a JPEG copy of each selection with a longest edge of at most **2,048 pixels** and a size of at most **1 MB (1,000,000 bytes)**. The originals are left unchanged. Review the thumbnails and remove any unwanted image before tapping **Send**.

Choose a vision-capable model whose `POST /chat/completions` endpoint accepts OpenAI-compatible `image_url` parts containing JPEG data URLs. A model appearing in the catalog doesn't establish that it supports images. Text-only requests use ordinary text content. Streaming, stopping a reply, and viewing partial responses are supported.

## What is shared and what is backed up?

- **Before installing, note that chat history, provider profiles, and sent JPEGs are excluded from iPhone backups. They will not be restored automatically after changing or erasing your iPhone. Keep original photos and any records you need separately.**

- Picking a file adds it to the draft. Sending shares the encoded JPEG with the conversation's provider. **A later text-only follow-up in that conversation sends earlier images again** as part of its completed message history. Incomplete assistant replies are excluded. Start a new conversation to leave the earlier images out or if the encoded request exceeds the 16 MiB limit.
- The selected provider's data policy applies to all content it receives. Deleting a local thread cannot recall messages or images already sent. The system pickers give Permuse access to selected items without requesting full Photos access.
- The local library includes sent JPEGs, conversation history, and provider profiles. Permuse writes it atomically under Application Support with complete file protection. The library and its on-device recovery copies are excluded from device backups. Keep your originals and don't rely on a phone restore to recover chats or provider profiles.
- Provider keys are stored separately in Keychain using `WhenUnlockedThisDeviceOnly`. They do not migrate to another device. Enter a live key only in the app. GitHub Actions needs no provider keys, Apple credentials, certificates, or provisioning profiles.

## Build locally on macOS

Install Xcode and an available iPhone simulator runtime for iOS 17 or later. From a clean Git checkout, run the following commands, replacing `<UDID>` with an available iPhone ID from the device list.

```sh
bash scripts/xcodegen.sh
xcrun swift test
xcrun simctl list devices available
xcodebuild test -project Permuse.xcodeproj -scheme Permuse -destination 'platform=iOS Simulator,id=<UDID>' -parallel-testing-enabled NO
bash scripts/package.sh
(cd dist && shasum -a 256 -c SHA256SUMS)
```

XcodeGen 2.44.1 is downloaded and checksum-verified. Packaging requires a Git commit and a checkout with no staged, unstaged or non-ignored untracked changes. It writes the unsigned arm64 iPhoneOS IPA, matching source ZIP, checksums and build record to `dist/`. Relative `OUTPUT_DIR` values resolve from the repository root. From a source ZIP you can generate and open the Xcode project, but packaging the matching source requires the Git checkout.

See [delivery status](STATUS.md) for the checks still needed on this revision, [installation and verification](SIDeloading.md) for the device procedure, and [design references](DESIGN-REFERENCES.md) for the interface design.
