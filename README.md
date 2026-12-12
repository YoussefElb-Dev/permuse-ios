# Permuse for iPhone

Permuse is a native SwiftUI chat client for people who want to bring their own OpenAI-compatible AI provider. It has no hosted account or relay.

## Included

- Near-black graphite UI with warm neutral text, native system Dynamic Type, VoiceOver labels, and Reduce Motion behavior.
- Chat, Library, and Providers tabs.
- Custom HTTPS provider profiles and an NVIDIA NIM preset (`https://integrate.api.nvidia.com/v1`).
- Per-provider model discovery from `/models`, searchable models, and an explicit exact-ID manual fallback.
- Provider keys stored in Keychain with `WhenUnlockedThisDeviceOnly` accessibility.
- Atomic, protected local conversation history.
- Streaming OpenAI-compatible `/chat/completions`, cancellation, bounded responses, partial reply recovery, and no automatic retry.
- Conversation routes pinned to the provider UUID and model selected when the thread begins.

## Build locally on macOS

Install [XcodeGen 2.44.1](https://github.com/yonaskolb/XcodeGen/releases/tag/2.44.1), then:

```sh
xcodegen generate
xcodebuild test -project Permuse.xcodeproj -scheme Permuse \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6'
```

For a local unsigned device archive:

```sh
xcodebuild archive -project Permuse.xcodeproj -scheme Permuse -configuration Release \
  -sdk iphoneos -archivePath build/Permuse.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM='' CODE_SIGN_STYLE=Manual SKIP_INSTALL=NO
mkdir -p Payload
cp -R build/Permuse.xcarchive/Products/Applications/Permuse.app Payload/
zip -qry Permuse-unsigned.ipa Payload
rm -rf Payload
```

The checked-in GitHub Actions workflow runs the Core Package tests, iOS unit tests and UI tests on an iPhone 16 Pro simulator, then creates the unsigned `iphoneos` IPA and a reproducible source ZIP. See [STATUS.md](STATUS.md), [DESIGN-REFERENCES.md](DESIGN-REFERENCES.md), and [SIDeloading.md](SIDeloading.md).

## Configure a provider

1. Open **Providers** and choose NVIDIA NIM or Custom provider.
2. Enter the provider's HTTPS API root, its bearer key, and optionally an exact model ID.
3. Save. Permuse asks that provider's `/models` endpoint and keeps its catalog separate from every other provider.
4. Start a new conversation, choose a model, and send. The composer always shows the pinned provider and model.

A provider must support the OpenAI-compatible JSON shapes for `GET /models` and `POST /chat/completions`. Streaming uses Server-Sent Events with `data:` records and `[DONE]`.
