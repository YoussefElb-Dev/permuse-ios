# Permuse for iPhone

Permuse is a native SwiftUI chat client for people who want to bring their own OpenAI-compatible AI provider. It has no hosted account or relay.

## Included

- Near-black graphite UI with warm neutral text, native system Dynamic Type, VoiceOver labels, and Reduce Motion behavior.
- Chat, Library, and Providers tabs.
- Custom HTTPS provider profiles and an NVIDIA NIM preset (`https://integrate.api.nvidia.com/v1`).
- Per-provider model discovery from `/models`, searchable models, and an explicit exact-ID manual fallback.
- Models show readable names (for example, `gpt-6.2-sol` → **GPT 6.2 Sol**). The picker shows and searches both the display name and the exact API ID; requests always use the latter.
- Provider keys stored in Keychain with `WhenUnlockedThisDeviceOnly` accessibility.
- Atomic, protected local conversation history.
- Streaming OpenAI-compatible `/chat/completions`, cancellation, bounded responses, partial reply recovery, and no automatic retry.
- Conversation routes pinned to the provider UUID and model selected when the thread begins.

## New in 1.2

- Long-press a message and choose **Branch from here** to continue from that point on another model. Both conversations remain in the library.
- Open **+ → Model presets** to save the current provider, model and effort with reusable instructions.
- From Safari or Notes choose **Share → Permuse**. Save the draft, then open the shared inbox under **+**. Review the text and destination before sending. The app and extension require matching App Group provisioning.
- Choose **+ → Attach a screenshot or photo** to send an image with a question to a vision-capable model. The app downsizes it locally and includes it in subsequent conversation context.
- **+ → Find in chat** jumps to a message; **Export Markdown** writes the conversation to Files with code fences preserved. Images are represented by a label in the export.
- Replies record elapsed time and the provider-reported model and token count when supplied. Enable **Request token counts** only on providers supporting streaming usage events.
- The app opts into high refresh rates on supported phones, avoids re-rendering unchanged message rows while streaming, and uses system-driven animations that respect Reduce Motion. Actual frame rate depends on hardware and load.

## Build and verify (macOS)

Use Xcode 16.4, including an iOS 18.5 simulator runtime. From the root of a Git checkout:

```sh
export DEVELOPER_DIR=/Applications/Xcode_16.4.app/Contents/Developer
bash scripts/xcodegen.sh  # downloads XcodeGen 2.44.1 and checks its SHA-256
swift test
xcodebuild test -project Permuse.xcodeproj -scheme Permuse -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.5' -parallel-testing-enabled NO
bash scripts/package.sh   # creates the unsigned arm64 iPhoneOS IPA and source ZIP in dist/
(cd dist && shasum -a 256 -c SHA256SUMS)
```

For a local build from the source ZIP rather than Git, run the first three commands and open `Permuse.xcodeproj` in Xcode. The source packaging/verification step requires a Git checkout of the exact revision. Tool versions and source are pinned; a fresh Xcode archive is not promised to be byte-for-byte identical to the published IPA.

The [private release](https://github.com/YoussefElb-Dev/permuse-ios/releases) contains **Permuse-1.0.0-unsigned.ipa**, **Permuse-1.0.0-source.zip**, `SHA256SUMS`, and `BUILD.txt`. The release notes identify the exact green run and distinguish simulator work from device installation and live provider calls. See [the release checklist](STATUS.md), [design references](DESIGN-REFERENCES.md), and [sideloading instructions](SIDeloading.md).

## Configure a provider

1. Open **Providers** and choose NVIDIA NIM or Custom provider.
2. Enter the provider's HTTPS API root, its bearer key, and optionally an exact model ID.
3. Save. Permuse asks that provider's `/models` endpoint and keeps its catalog separate from every other provider.
4. Start a new conversation, choose a model, and send. The composer always shows the pinned provider and model.
5. Tap **Effort** at the top of the chat to choose **Auto**, **Low**, **Medium**, or **High** for subsequent messages in this conversation. Auto omits `reasoning_effort` and uses the provider default. Explicit levels require support from the selected model; switch back to Auto if the provider rejects them.

A provider must support the OpenAI-compatible JSON shapes for `GET /models` and `POST /chat/completions`. Streaming uses Server-Sent Events with `data:` records and `[DONE]`.