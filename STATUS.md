# Permuse release status

1.9.1 (12) includes durable text and attachment drafts, draft-switch confirmation, Library filters and labels, chat rename and reading-position recovery, new-message counts, failed-request retry, clearer reply states, model favorites, key-free settings export, optional private notifications, hardware-keyboard shortcuts, landscape chat and Library, and configurable long-press actions. It also includes the direct Photos/Files picker, guarded library recovery, bounded request preview and editable continuation. Actions runs Core/package checks and the unsigned archive. Simulator validation is available through the optional workflow input. Device notification delivery requires an iPhone check.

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
