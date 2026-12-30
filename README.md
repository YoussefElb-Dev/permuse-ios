# Permuse for iPhone

Permuse is a native SwiftUI chat client for people who want to bring their own OpenAI-compatible AI provider. It has no hosted account or relay.

There is also an [Android edition](android/README.md). The two apps have different feature sets; the list below describes the iPhone app.

## Permuse 2.6.3 for iPhone

The default **Black glass** theme uses a near-black canvas, silver controls and a new version of the Permuse mark. Open **Providers → Appearance** to choose OLED black, a light theme, a custom accent or less transparency. iOS 26 uses native Liquid Glass. iOS 17 and 18 use material controls with the same layout.

### What's new

- If a model says a photo is missing, open **Providers → your provider → Test image input**. For providers that support the Responses API, **Edit provider → Use Responses API for photos** lets you try that endpoint with the same model. Each test sends one generated picture after confirmation and may incur a charge.
- The composer keeps its controls above the keyboard. In landscape, Chat expands while typing and the conversation list returns when you leave the editor.
- Copy, Quote and Regenerate share one row on the latest reply. Open **More reply actions** for Ask Aside and timing. Older replies keep their full menu.
- In Explore, use **Pin tools** or hold a tile to keep your favorites at the top. In Library, reply previews are optional, off by default and hidden for protected conversations and under Privacy Shield.
- The image prompt has a permanent label. Setup, generation, editing and retry each show the next relevant action. Retrying a failed render requires confirmation.

### Live motion

The Permuse mark turns inside two smooth vector rings, even while you type. The logo requests 60 frames per second while it’s visible and moves more gently as you compose. Tap it for a double ripple. A countdown ring shows the time left to undo. When you send, the message lifts into the chat and the button pulses. Three lights weave together while you wait, then a wave moves beneath the streaming reply.

During image generation and editing, a beam travels across a small moonlit landscape. The timer shows elapsed time. A thumbnail of the result appears after it saves to your gallery.

Turn motion off under **Providers → Appearance → Live motion**. Reduce Motion also disables it. The continuous highlights pause in Low Power Mode and while the app is inactive.

### Send photos in Chat

1. Connect a provider and select a chat model with image input. The Images tab has separate settings for generating and editing pictures.
2. Tap the photo icon beside **+**. Choose **Photos**, **Take a photo**, **Files** or **Paste screenshot**. You can attach up to four still images. A supported original image file also uses one slot.
3. Check the thumbnails. Tap one to zoom or use **Manage photos → Mark up photo** to crop, draw, add arrows or text, blur, or cover details. Use **Cover** for sensitive text because blur can leave it recognizable. Save replaces just that draft copy. The same menu lets you caption and reorder photos. Tap **×** to remove one, then **Undo** within five seconds to restore it before editing the draft. A pending edit or import blocks Send.
4. If the model is text-only, tap the model picker. In an existing conversation, choose **Copy photo draft to a new chat** to keep your text and attachments without taking earlier messages to the new provider. Review the destination before sending.

Follow-up messages include earlier photos unless you exclude their turns in **Chat tools → Send preview**. With Privacy Shield on, review attachments under **Privacy Shield & limits**. Monthly caps block requests with unmetered images or file attachments.

Chat Completions remains the default. When you enable **Use Responses API for photos**, any request containing photos uses `/responses` at the same provider, with streaming off and `store: false`. Text-only requests still use Chat Completions. Check **Send preview → Request details** for the selected API. Permuse never retries a photo through a second endpoint automatically. If you switch the provider’s default model, start a new chat to use it.

## Chat and offline tools

- **Undo send** gives you five seconds after tapping Send in the main chat composer. Tap **Undo** to return to the draft or **Send now** to skip the delay. Leaving the chat cancels the countdown. Voice, temporary chats, retries and requests you explicitly approve in a review screen use their own send controls.
- Open **+ → Customize composer** to switch off Undo send, reorder or hide shortcuts, or add Favorite models. By default Chat tools, Photos and Reasoning sit on the left. Voice and Send sit on the right. When you type, Expand takes the place of Voice.
- **Long-press the current model** to pick a starred model. In a pinned conversation, this opens a new chat with a copy of your draft and attachments. The original thread retains its history and draft. No message is sent by switching.
- **Queue & send next** appears while a reply streams. Type a follow-up and tap it to send after a successful answer, with a five-second countdown. Start typing another draft, pause, open the queue, or leave Chat to hold remaining messages for review. Media, location requests and one-time exclusions require manual review. **Add to queue** stores text without scheduling a send. Tap the count to edit, reorder, or delete queued text. **Load next** moves one item into an empty composer.
- **Regenerate** below the latest completed answer opens a review of the exact request. Approve to request another answer, which may incur a charge. Swipe the answer counter or use its arrows to switch versions. The displayed answer is used for follow-ups. Only the selected answer goes into Markdown exports and portable backups. Alternate replies and queued text stay in the local library.
- Tap the **context ring** beside your message to open Send preview. The arc shows how much of the model’s context window your text and reply reserve take up. A document without a ring means the limit is unknown. You can set it in Send preview. An exclamation mark means the estimate exceeds the limit. Estimates exclude media and live lookups. **Summarize earlier messages** selects excerpts on device, prioritizing goals, constraints and decisions. Choose how many recent exchanges to keep, edit the summary, then apply it for one send or undo it. The original messages and their attachments remain in your library.

The message field grows upward to three lines in portrait. Tap the expand icon for a full-screen editor, including attachment previews. You can keep typing while a photo loads. Replacing the draft, changing the destination or locking the workspace cancels pending imports.

- **Check vision:** Open **Providers → your provider → Test image input**. Confirm the exact model ID and destination. This optional, potentially billable test sends a generated four-digit image and its fixed question, never a personal photo or conversation. A mismatch is inconclusive. Existing chats stay pinned to their original model, even if the default changes.
- **No vision or no connection:** Attach photos and tap **Read on iPhone**. Review the recognized text and possible subjects. Keep the photos or replace the draft photos with notes for a text-only model. Check **Send preview** for earlier photos and original files. This is not full visual reasoning.
- **Original files:** With original-file uploads enabled, original JPEG, PNG, WebP and GIF uploads use image parts and keep the original bytes, including possible metadata. For a resized copy without source metadata, use **Attach image to draft** instead.
- **Offline commands:** Try `/calc 12 * 4`, `/convert 32 F to C`, `/count some text`, `/checklist` or `/dedupe` followed by one item per line. Tap the CPU icon to review the result. **Use result** replaces the command and keeps attachments. No automatic send. `/local` followed by a question uses Apple Intelligence on supported devices only, with no cloud fallback. These commands use just the command text, not chat history, files, memory or keys.
- **Skills & memory:** Select **Visual analyst**, **Task planner**, or **Debugging partner** for a regular provider-backed chat. Skills are optional instructions, not permission to execute external actions.

## Included

- A black reading surface, adaptive translucent controls, Dynamic Type, VoiceOver labels and Reduce Motion support.
- Chat, Images, Explore, Library, and Providers.
- Custom HTTPS provider profiles and an NVIDIA NIM preset (`https://integrate.api.nvidia.com/v1`).
- Per-provider model discovery from `/models`, searchable models, and an explicit exact-ID manual fallback.
- Models show readable names (for example, `gpt-6.2-sol` → **GPT 6.2 Sol**). The picker shows and searches both the display name and the exact API ID; requests always use the latter.
- Provider keys stored in Keychain with `WhenUnlockedThisDeviceOnly` accessibility.
- Atomic, protected local conversation history.
- Streaming OpenAI-compatible `/chat/completions`, cancellation, bounded responses, partial reply recovery, and no automatic retry.
- Conversation routes pinned to the provider UUID and model selected when the thread begins.

## Changes for 2.0.0 (13)

- Unsent text, photos and file drafts restore after relaunch. Switching conversations offers Keep draft, Discard draft and Stay here.
- Library filters by date, provider, model and conversation labels. Rename from the chat title menu, restore the reading position, see new-message counts and retry failed requests with their original attachments.
- Favorite models lead the picker. Provider settings export to JSON without API keys or conversations. Model capability indicators use metadata supplied by the provider and show unknown when metadata is absent.
- Choose the message long-press action from the chat title menu. Hardware keyboards support Command-Return to send from the composer, Command-F for Library search and Command-1 through Command-5 for navigation. Wide landscape layouts show Chat and Library side by side outside the editor.
- Reply-complete notifications require opt-in under Privacy and shortcuts. Reply previews are hidden by default and stay generic for protected content. Delivery requires the reply to finish while iOS is still running the app in the background.
- Attach up to four Photos or Files images directly beside the chat composer. Preview and remove photos before sending. Permuse makes a metadata-free JPEG copy on the iPhone, capped at 2,048 pixels and 1 MB per photo, while leaving the original unchanged. Image-only messages and follow-ups keep attachments in the pinned conversation context. The receiving model must support images.
- The native iPhone tab bar uses the bottom edge of the window. The earlier iOS material pill and the large-text section picker sit directly above the home-indicator safe area. Android also keeps the navigator and composer together and hides the navigator while typing.
- If a provider stops at its output length limit, the partial answer stays in the transcript. **Continue in draft** adds the end of that answer to an editable follow-up on the same model. Nothing is resent until you tap **Send**. If the provider reports a content filter, the app shows the reason instead.
- **Chat tools → Send preview** shows how much text the next request includes. **Keep only the last 3 exchanges** omits older turns from that send without deleting history or restoring manually excluded messages. Above 1 MB of selected text, Permuse keeps your draft and asks you to trim it before contacting the provider. Model token limits may be lower.
- For a signed TestFlight or App Store build, follow the [distribution guide](DEPLOYMENT.md). The [release status and feature priorities](STATUS.md) distinguish implemented work from checks that require Apple or a live provider.

## Reading and navigation

Tap outside the composer to dismiss the keyboard. Choose **Chat tools → Chat reading size** for Standard, Large or Extra large text. Tap **Quote** below the latest reply or open the actions menu on an older reply, or long-press a sent message and choose **Quote in reply**, to append an editable excerpt to your draft. These controls are also available in the Android edition.

With a provider and model selected, ask **“What’s the weather?”**. The first local request prompts for iOS location access. Permuse uses approximate coordinates for Open-Meteo and supplies the current conditions to the selected chat provider. Use **Chat tools → Live location** to control automatic lookups, or change the iOS permission in Settings.

Chat puts the model in the conversation header and keeps the composer close to the keyboard. While a reply streams, scroll back to read earlier messages; use the jump button to return to the latest reply. Images puts the prompt and image first, with provider and output options under **Image settings**. Explore groups tools by task, and Library and Providers use the same reading layout as the rest of the workspace.

The drawer follows your finger from the leading edge, including in right-to-left layouts. Transitions keep text at full scale. Reduce Motion switches moving controls to immediate changes or short fades, and accessibility text sizes use a full-width section picker.

## Creating and editing images

Open **Images**. If you haven’t set up a provider, tap **Connect image provider**. The app keeps your draft when you switch tabs. With a saved connection, tap **Choose provider** and select it. **Auto** shows the model it will use. It prefers models the provider lists with image output, then looks for familiar image model names. Tap **Model** to search, refresh the list, or pick a specific model. If the provider omits image models, you can try a common ID or enter a custom one. Selecting a different provider resets the image model to Auto. Your chat model stays the same.

Choose a **Style** underneath the prompt to preview optional instructions for Cinematic, Realistic, Anime, Watercolor, Illustration or Ink. The original prompt stays editable. An elapsed timer runs during generation and editing. Enable **Image settings → Notify when saved** for a generic completion alert. You can change tabs while a render runs. Keep Permuse open because moving it to the background cancels the render.

In **Saved**, search by prompt, provider, model or style. The calendar filters results by day. With at least two saved images, tap **Compare** and choose two images to see them side by side. Swap sides to compare the prompts and settings.

Describe the result or tap an example to fill the prompt locally. **Edit** accepts a photo or a gallery image. Switching tabs keeps an active render and edit session in the unlocked workspace. Moving the app to the background clears that session. Open a finished image to share it, reuse its prompt, edit it, or add it to a chat draft. If all four slots are occupied, you can replace the first photo after confirmation. The local gallery is separate from conversations. Generation and editing require the corresponding OpenAI-compatible image endpoints.

Open **Explore**, or type a command in the composer:

| Command | Action |
| --- | --- |
| /image followed by a description | Open Images with the prompt ready, review the destination and tap Generate. |
| /skills | Pick or create a skill, import or export instruction Markdown, and manage global or project memories. Only notes you explicitly save are remembered. Temporary chats do not use them. |
| /plugins | Run the calculator, unit converter or date tool offline. Connect an HTTPS MCP server using Streamable HTTP, JSON or SSE replies and an optional bearer token. Review calls before running them, then edit the result before adding it to your draft. |
| /voice | Start a hands-free conversation using iPhone speech recognition, the selected chat model, and spoken replies. Pause or interrupt at any time. |
| /search followed by a question | Search with a provider supporting the Responses API web search tool. Results show provider-supplied HTTPS citations. |
| /canvas followed by text | Request a rewrite of one paragraph, compare, accept or undo the change, and return your document to chat. |
| /preview | Review instructions, earlier messages and attachments, and omit items from the next request. |
| /help | See capabilities, permissions and provider requirements. |

**Providers → OpenAI API** sets the official API base URL. A ChatGPT subscription does not supply API credentials or cover API charges. Permuse does not sign in to ChatGPT, sync its history or install GPT Store apps. Its skills are declarative instructions; remote plugins use MCP. Provider capabilities and fees vary. Images, canvas, web and remote plugin calls can incur charges outside the chat token meter.

## New in 1.4

Tap **+** beside the composer. **Drive & Files** can open iCloud Drive or any compatible location enabled in the iPhone Files app, including Google Drive and OneDrive. Sign in to the cloud provider’s iOS app, enable it in **Files → Browse → … → Edit**, then choose files (up to 32 MB each). Where the provider supports folder selection, choose **Connect a folder** to browse and search it again later. For a Google-native document that Files cannot export, use the Google Docs app to export PDF or DOCX and share that copy. Previously imported copies remain on the phone when a folder is disconnected.

**Ask your imported files** searches their extracted text on this device. Select passages across documents, add a question and review the draft. Cloud folder browsing searches names; content search covers only files already imported. Files, events, contact information and location are not automatically added to future drafts. As with other messages, anything you send becomes part of that conversation’s history.

- **Location** lets you type a place or request a single location fix. Approximate coordinates are the default; exact coordinates require a separate selection and iOS Precise Location access. There is no background location tracking.
- **Camera, scan & voice** lets you ask about a photo, turn selected scan pages into editable text, or dictate a message. Use an image-capable model for photos. Long-press an assistant reply and choose **Read aloud** for speech playback.
- **Personal organizer** lets you select individual contact details, events from a seven-day window, or reminders from one of your lists. You can also explicitly create a calendar event or reminder.
- **Permissions & connections** shows the current access settings. iOS requests permission when you use a tool. You can revoke access from Settings or disconnect a folder in Drive & Files.

## New in 1.3

Long-press a question to **Edit and resend**, then swipe between versions under **+ → Compare prompt versions**. Use the conversation map to return to another branch. Save whole messages from their menus, or bookmark just one code block.

**Projects and files** groups chats, instructions and source files. Start a project chat and select the pages or sections to include. **Search all chats** jumps to a matching message. **Prompt templates** support named fields like [language]. **Create handoff brief** asks the current provider for an editable summary to use in a fresh chat.

**Privacy and shortcuts** protects the app with Face ID or device passcode. Open a project and choose **Protect with Face ID or passcode** to lock only that project. Protected chats, files, and bookmarks are hidden until you unlock it, and project access expires when the app backgrounds. A **temporary chat** keeps its transcript and attachments in memory. Closing it discards them locally; the selected provider has its own retention policy. In Shortcuts, pass selected or dictated text and an optional preset to **Prepare Permuse Draft**. You can assign that shortcut to the Action Button on supported iPhones.

**Usage and spending** groups reported token usage by provider and model and estimates cost using your input and output prices per million tokens. Missing counts and unknown costs are marked. The monthly budget alert is local to the app.

### File compatibility

Use the Files picker under **+ → Projects and files**, or share a file to Permuse and import it from the shared inbox. For a shared photo, choose **Attach to chat** to add a resized copy directly to your draft. Permuse keeps the original locally. It accepts individual regular files up to **32 MB**, including unknown extensions.

| Input | Options |
| --- | --- |
| PDF | Select page text with citations back to the local PDF, or attach a scanned page as an image to a vision model. |
| Text, code, CSV, JSON, HTML, RTF | Review extracted text and include it in the draft. |
| DOCX, PPTX, XLSX, OpenDocument, EPUB | Select document text, slides, sheets or sections; layout and embedded media remain in the original. |
| Images | Attach a resized JPEG to a vision model. |
| ZIP and other formats, including binary, audio and video | Retain and share the original, preview where supported by iOS, or attach it to a compatible provider. Generic ZIPs show a listing of names. |
| Webpage | Open **Bring a webpage into chat**, read an HTTPS URL, and choose paragraphs for the draft. The original link is retained. Signed-in, redirected or JavaScript-only pages may need text shared from Safari. |

To send original files, enable **Accept original file attachments** for a provider that supports them. JPEG, PNG, GIF and WebP files use image parts. Permuse sends a JPEG copy of HEIC and other supported raster formats and keeps the original on your phone. Text extraction is bounded to 240 KB per file and 150 PDF pages. A single draft supports 100 KB of text. Directories are not imported.

## New in 1.2

- Long-press a message and choose **Branch from here** to continue from that point on another model. Both conversations remain in the library.
- Open **+ → Model presets** to save the current provider, model and effort with reusable instructions.
- From Safari or Notes choose **Share → Permuse**. Save the draft, then open the shared inbox under **+**. Review the text and destination before sending. The app and extension require matching App Group provisioning.
- In **+ → Compose**, choose **Attach photos** or **Attach photos from Files**. Sending shares the prepared images with your selected model. Follow-ups include earlier photos unless you omit their messages in **Send preview**.
- **+ → Find in chat** jumps to a message; **Export Markdown** writes the conversation to Files with code fences preserved. Images are represented by a label in the export.
- Replies record elapsed time and the provider-reported model and token count when supplied. Enable **Request token counts** only on providers supporting streaming usage events.
- The app opts into high refresh rates on supported phones, avoids re-rendering unchanged message rows while streaming, and uses system-driven animations that respect Reduce Motion. Actual frame rate depends on hardware and load.

## Build and verify (macOS)

Pushes to `main` build the unsigned IPA and debug APK. For full validation, dispatch **Build Permuse IPA and APK** with **simulator_tests** enabled. This also runs Swift Core, Android lint, JVM, Chromium and contract checks, and the app and UI suites on iPhone 17 (iOS 26.2) and iPhone 16 Pro (iOS 18.5).

For local testing with Xcode 26.2, run these commands from the root of a clean Git checkout. The simulator helper creates a disposable iPhone and adds sample photos for the real Photos picker test.

```sh
export DEVELOPER_DIR=/Applications/Xcode_26.2.app/Contents/Developer
bash scripts/xcodegen.sh  # downloads XcodeGen 2.44.1 and checks its SHA-256
swift test
device=$(python3 scripts/ci_simulator.py native)
xcodebuild test -project Permuse.xcodeproj -scheme Permuse -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO
xcrun simctl delete "$device"
bash scripts/package.sh   # creates the unsigned arm64 iPhoneOS IPA and source ZIP in dist/
(cd dist && shasum -a 256 -c SHA256SUMS)
```

For a local build from the source ZIP rather than Git, run the first three commands and open `Permuse.xcodeproj` in Xcode. The source packaging/verification step requires a Git checkout of the exact revision. Tool versions and source are pinned; a fresh Xcode archive is not promised to be byte-for-byte identical to the published IPA.

See [releases](https://github.com/YoussefElb-Dev/permuse-ios/releases) for published unsigned IPAs, matching source, checksums and build records. Follow the [sideloading guide](SIDeloading.md) to sign the app and share extension for personal use.

## Configure a provider

1. Open **Providers** and choose OpenAI API, NVIDIA NIM or Custom provider.
2. Enter the provider's HTTPS API root, its bearer key, and optionally an exact model ID.
3. Save. Permuse asks that provider's `/models` endpoint and keeps its catalog separate from every other provider.
4. Start a new conversation, choose a model, and send. The composer always shows the pinned provider and model.
5. Tap **Effort** at the top of the chat to choose **Auto**, **Low**, **Medium**, or **High** for subsequent messages in this conversation. Auto omits `reasoning_effort` and uses the provider default. Explicit levels require support from the selected model; switch back to Auto if the provider rejects them.

A provider must support the OpenAI-compatible JSON shapes for `GET /models` and `POST /chat/completions`. Streaming uses Server-Sent Events with `data:` records and `[DONE]`.
