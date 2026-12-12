# Permuse delivery status

Updated: 2026-12-12

## Implemented and inspected (runtime evidence follows)

- [x] A new private GitHub repository exists at `YoussefElb-Dev/permuse-ios`.
- [x] An isolated workspace is used at `C:\Users\youss\Projects\permuse-iphone-59uptxxi`.
- [x] App name, bundle identifier, version `1.0.0 (1)`, and iOS deployment target `17.0` are defined.
- [x] Original Permuse folded page mark was generated once and added as the app icon and in-app seal.
- [x] Near-black canvas, graphite surfaces, warm neutral text, serif display headings, and system Dynamic Type are implemented.
- [x] Three tabs exist: Chat, Library, and Providers.
- [x] Chat composer shows the pinned provider and model before sending.
- [x] Existing conversations keep their provider UUID, provider name, and model.
- [x] Custom HTTPS OpenAI-compatible providers are configurable.
- [x] NVIDIA NIM is available as a prefilled provider preset.
- [x] Per-provider `/models` discovery removes blanks, deduplicates IDs, and sorts them.
- [x] Manual model entry is explicit and retained as a provider-scoped fallback.
- [x] Key values use `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`; they are excluded from the JSON library.
- [x] Conversation JSON is stored under Application Support with complete file protection and atomic writes.
- [x] Streaming accepts SSE comments, CRLF, multiline data, Unicode split across bytes, `[DONE]`, and finish reasons.
- [x] Network redirects are declined and unsafe base URLs, credentials, query strings, and route suffixes are rejected.
- [x] Response size caps, cancellation, bounded URL sessions, and provider status errors are implemented.
- [x] Partial replies remain visible when stopped; interrupted writing entries recover as stopped after relaunch.
- [x] Reduce Motion changes waiting glow to a static dot; VoiceOver gets status announcements; controls use Dynamic Type.
- [x] Chat answers support selectable text, code blocks, code-copy and reply-copy feedback with five-minute local paste expiration.
- [x] Swift Package contract suite passed on GitHub Actions run `49034597121` before the app target was added.
- [x] XcodeGen project definition and unsigned IPA workflow are included in source.

## Release gates and evidence

- [x] Full application and original two app-hosted/two UI tests passed on the iPhone 16 Pro / iOS 18.5 simulator in [run 49036530116](https://github.com/YoussefElb-Dev/permuse-ios/actions/runs/49036530116). That run was **not** a release: the device archive built, but package validation rejected its bundle metadata.
- The final [v1.0.0 release record](https://github.com/YoussefElb-Dev/permuse-ios/releases/tag/v1.0.0) lists the exact passing revision, CI run, expanded suite counts and SHA-256 values. `BUILD.txt` and `SHA256SUMS` accompany the files. Final release status is established by that record, not by a source tick box.

## Pending or requiring user hardware/account

- [ ] Physical iPhone installation, signing/provisioning, Keychain behavior on a locked device, VoiceOver, and Reduce Motion require the user’s iPhone.
- [ ] Live provider checks require a user-supplied provider key; no key is committed or placed in GitHub Actions.
- [ ] Apple App Store submission, privacy nutrition labels, support URL, screenshots, and distribution certificate are outside this unsigned build.
- [ ] The generated icon has not been evaluated on a physical Home Screen at every appearance and icon-size context.