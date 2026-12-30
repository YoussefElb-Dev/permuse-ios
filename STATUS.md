# Permuse release status

Version 2.6.3 (30) adds a per-provider Responses API option for photos, including follow-ups and the generated image test. It checks the original attachment against the reviewed draft, validates image decoding before fallback, and keeps the sidebar pin independent of the conversation menu.

Version 2.6.2 (29) overhauls iOS image decoding, 8-bit sRGB JPEG normalization, magic-byte MIME sniffing, HEIC and non-web raster original conversion to image parts, picker fallback resilience, and vision probe reply diagnostics. It also removes the focus border from the Image Studio prompt field.
Version 2.6.1 (28) removes the white focus border around the chat composer while typing and normalizes image MIME aliases and parameters so original image files encode as image parts.
Version 2.6.0 (27) adds drawer delete Undo, row context menus, haptics, leading swipe-to-pin, quick filters with search match jumps, model-family token estimates, two-model reply comparison, and an expanded provider setup checklist.
Version 2.5.2 (26) restores the top list-style Images, Explore, Library, and Providers links inside the side menu above the conversation list.
Version 2.5.1 (25) restores the previous image-based animated logo and conversation menu, removes the inline drawer delete button, and styles the swipe-left Delete action as an oval Liquid Glass capsule.
Version 2.5.0 (24) updates the composer, landscape layout, photo management and request review. It adds pinned Explore tools, optional reply previews, accessible image prompts and state-aware generation controls. The chat header keeps the model visible during a response.
Version 2.4.5 (23) draws the welcome mark and rings as vectors and requests 60 frames per second while visible. Explore groups writing, web, voice and image tools by task. Images brings provider setup forward and adapts the controls to larger text. Chat makes offline recovery and context limits clearer.

Version 2.4.4 (22) animates the welcome mark while you compose and adds a countdown ring, outgoing message motion, thinking lights, a streaming waveform, and a developing print during image generation or editing. Version 2.4.3 (21) enlarges the composer icons and shows a tappable context ring beside the message field. The default layout keeps three on the left and two on the right with separate 44-point tap targets. Version 2.4.0 (18) added a customizable composer, undo send, a follow-up queue, alternate replies, quick favorite switching, a text context meter, editable summaries, and local photo markup. Images gains automatic model selection, style presets, gallery search and comparison, a timer, and optional completion alerts. For installation and signing details, see [Sideloading](SIDeloading.md).

## What the tests cover

The optional simulator workflow runs the app and UI suites on iOS 26.2 and 18.5. It adds two bundled sample pictures to each disposable simulator. The tests cover the native Photos picker, a photo-only message, a follow-up with the original image, multiple photos, failure recovery and temporary chat isolation. Tests use synthetic data and local providers. No provider credentials are needed.

## Before sharing the candidate

- Run the Core, app and UI suites on Xcode 26.2. Exercise the native navigator on iOS 26.2 and material navigation on iOS 18.5. Confirm photo selection and removal, image-only sends, follow-up context, accessible previews, composer keyboard behavior, recovery refusal/retry, and that drawer/navigation remain intact.
- On an actual iPhone, test the signed app and extensions together, VoiceOver, app locking, camera and microphone access, Photos and Files import, and the user’s chosen image-capable provider.
- Confirm the selected Apple team owns all three bundle IDs and the shared App Group. Export the signed IPA, validate it with Apple, then complete the privacy disclosures, support and policy URLs, screenshots and reviewer instructions. An unsigned CI artifact cannot be submitted to TestFlight.

## Where to invest next

| Priority | Feature | What users should be able to do |
| --- | --- | --- |
| Before a public launch | Provider setup diagnostics | Identify a bad key, model ID or unsupported feature during onboarding. Run paid capability checks only on request. |
| Next for long chats | Model-specific context budgets | See estimated tokens, reserve room for an answer and preview exactly which messages a smaller model would omit. Today the app measures text bytes; that is not a model tokenizer. |
| Next for experimenting | Regenerate and compare answers | Request another answer from the same model and switch between alternatives without replacing the original or resending omitted attachments. Prompt revisions already exist. |
| After the first release | Portable encrypted backup and restore | Restore conversations, attachments and project relationships on a second phone. Keep provider credentials and temporary chats out of the archive. |

## Android 1.10.0 update

Android now supports up to four chat photos, retains them with their user turn for follow-ups, checks declared model vision capability, and offers a generated-image vision probe. Photo imports adapt quality and resolution to a 4 MB request budget. Replies stream, chat replies render safe Markdown, provider reply timeouts are configurable, and generated-print bytes live in private native files. The Android picker state survives activity recreation.

The 1.10.0 APK is built on Windows. It is signed with a local side-loading key, not a Play Store key. The iOS workflow builds an unsigned IPA using Xcode on a macOS runner.
