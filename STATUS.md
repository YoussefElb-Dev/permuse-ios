# Permuse release status

1.9.0 (10) is based on the 1.8.0 source and visual design. The existing [pull-request candidate run](https://github.com/YoussefElb-Dev/permuse-ios/actions/runs/49470758759) passed before the latest photo, recovery and test additions. A new Actions run must pass against the final release commit before its IPA is treated as verified.

The candidate retains the 1.8 workspace, Images, Explore, Library, Providers, drawer, chat, original icon and theme. It adds direct Photos/Files chat attachments, guarded local-library recovery, bounded request preview, and editable continuation of length-limited replies.

## Before sharing the candidate

- Run the Core, app and UI suites on Xcode 26.2. Exercise the native navigator on iOS 26.2 and material navigation on iOS 18.5. Confirm photo selection and removal, image-only sends, follow-up context, accessible previews, composer keyboard behavior, recovery refusal/retry, and that drawer/navigation remain intact.
- On an actual iPhone, test the signed app and share extension together, VoiceOver, app locking, permission paths, Photos and Files import, and a live image-capable provider. A physical device and real provider were not tested from this Windows workspace.
- Confirm the selected Apple team owns both bundle IDs and their App Group. Export the signed IPA, validate it with Apple, then complete the privacy disclosures, support and policy URLs, screenshots and reviewer instructions. An unsigned CI artifact cannot be submitted to TestFlight.

## Where to invest next

| Priority | Feature | What users should be able to do |
| --- | --- | --- |
| Before a public launch | Provider setup diagnostics | Identify a bad key, model ID or unsupported feature during onboarding. Run paid capability checks only on request. |
| Next for long chats | Model-specific context budgets | See estimated tokens, reserve room for an answer and preview exactly which messages a smaller model would omit. Today the app measures text bytes; that is not a model tokenizer. |
| Next for experimenting | Regenerate and compare answers | Request another answer from the same model and switch between alternatives without replacing the original or resending omitted attachments. Prompt revisions already exist. |
| After the first release | Portable encrypted backup and restore | Restore conversations, attachments and project relationships on a second phone. Keep provider credentials and temporary chats out of the archive. |
