# Permuse release status

2.0.0 (13) includes durable text and attachment drafts, draft-switch confirmation, Library filters and labels, chat rename and reading-position recovery, new-message counts, failed-request retry, clearer reply states, model favorites, key-free settings export, optional private notifications, hardware-keyboard shortcuts, landscape chat and Library, and configurable long-press actions. It also includes the direct Photos/Files picker, guarded library recovery, bounded request preview and editable continuation. Actions runs Core/package checks and the unsigned archive. Simulator validation is available through the optional workflow input. Device notification delivery requires an iPhone check.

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

## Android 1.10.0 update

Android now supports up to four chat photos, retains them with their user turn for follow-ups, checks declared model vision capability, and offers a generated-image vision probe. Photo imports adapt quality and resolution to a 4 MB request budget. Replies stream, chat replies render safe Markdown, provider reply timeouts are configurable, and generated-print bytes live in private native files. The Android picker state survives activity recreation.

The 1.10.0 APK is built on Windows. It is signed with a local side-loading key, not a Play Store key. The iOS source changes in this workspace have not been compiled or run; creating an IPA needs macOS, Xcode, and the proper signing identity.
