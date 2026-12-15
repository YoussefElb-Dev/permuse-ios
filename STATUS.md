# Permuse release status

1.9.0 (10) is a release candidate based on the [1.8.0 release](https://github.com/YoussefElb-Dev/permuse-ios/releases/tag/v1.8.0). The [1.8 simulator and unsigned packaging run](https://github.com/YoussefElb-Dev/permuse-ios/actions/runs/49458918357) is evidence for that earlier version only.

The candidate fixes the bottom navigator, explains incomplete provider replies and lets you prepare an editable continuation. The iPhone Send preview can narrow the next request to recent exchanges. See the [feature guide](README.md) for what the current apps support, and the [distribution guide](DEPLOYMENT.md) for signing.

## Before sharing the candidate

- Run the Core, app and UI suites on Xcode 26.2. Exercise the native navigator on iOS 26.2 and the material pill and accessibility picker on iOS 18.5. Confirm the composer clears the keyboard and that the drawer still works.
- Check Android with both gesture and three-button navigation, landscape, and the real keyboard. The [Chromium regression test](android/tests/test_navigation.py) covers the layout with simulated insets, not the native OS bridge.
- On an actual iPhone, test the signed app and share extension together, VoiceOver, app locking and permissions. Send, stop and resume a real conversation with a provider you intend to support. Use a test account and an explicit spending limit.
- Confirm the selected Apple team owns both bundle IDs and their App Group. Export the signed IPA, validate it with Apple, then complete the privacy disclosures, support and policy URLs, screenshots and reviewer instructions. An unsigned CI artifact cannot be submitted to TestFlight.

## Where to invest next

| Priority | Feature | What users should be able to do |
| --- | --- | --- |
| Before a public launch | Provider setup diagnostics | Identify a bad key, model ID or unsupported feature during onboarding. Run paid capability checks only on request. |
| Next for long chats | Model-specific context budgets | See estimated tokens, reserve room for an answer and preview exactly which messages a smaller model would omit. Today the app measures text bytes; that is not a model tokenizer. |
| Next for experimenting | Regenerate and compare answers | Request another answer from the same model and switch between alternatives without replacing the original or resending omitted attachments. Prompt revisions already exist. |
| After the first release | Portable encrypted backup and restore | Restore conversations, attachments and project relationships on a second phone. Keep provider credentials and temporary chats out of the archive. |
