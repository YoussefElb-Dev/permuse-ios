# Design references and original decisions

Permuse borrows interaction conventions from established AI chat products while using its own name, mark, copy, palette, and component geometry. These references were read on 2026-12-12:

- [ChatGPT on the App Store](https://apps.apple.com/us/app/chatgpt/id6448311069) — official listing, iPhone screenshot sources include `1_iPhone.jpg`, `2_iPhone.jpg`, `3_iPhone.jpg`, and `4_iPhone.jpg`.
- [Claude by Anthropic on the App Store](https://apps.apple.com/us/app/claude-by-anthropic/id6473753684) — official listing, iPhone screenshot sources include `US.png`, `Voice_Mode.png`, `Tools.png`, and `Build_App.png`.
- [Grok on the App Store](https://apps.apple.com/us/app/grok/id6670324846) — official listing, iPhone screenshot sources include `Grok_SS2_(App Store).jpg`, `Grok_SS3_(App Store).jpg`, `Grok_SS4_(App Store).jpg`, and `Grok_SS5_(App Store).jpg`.

## How these references were used

The official listing metadata and iPhone screenshot sources above were retrieved. The contact sheet did not render in the available image viewer; no pixel-level inspection, measurements, or verified screenshot comparisons are claimed. No Apple listing images or reference-app assets ship in Permuse.

The design brief translated the three references into choices a person can inspect in Permuse: keep the chat transcript central (ChatGPT reference), favor readable text over controls (Claude reference), and provide a direct dark entry screen (Grok reference). These are design goals, not claims about a particular screenshot. Our implementation adds a visible provider/model route, a graphite and paper palette, an original page-fold mark, and a waiting signal that stops at the first token.

## Black glass for iPhone 2.3

The default canvas is #0A0A0C, with a pure-black OLED option. Silver text and controls replace the old sage and orange accents. The original three-stroke mark keeps its silhouette in the polished app icon, the in-app seal and the plain high-contrast template. A separate glass ripple frames the mark on the welcome screen and the voice state during a conversation.

The editor and action row share one surface. Portrait drafts grow upward to three lines and then scroll. In landscape, the composer uses a compact row. A 44-point minimum hit area keeps the photo menu, tools and send controls usable. Open the full-screen editor to work on longer messages.

On iOS 26 the tab bar uses UIKit, and the header and composer use [SwiftUI Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views). On iOS 17 and 18 the same components use a material surface. Reduce Transparency and Increase Contrast use opaque custom controls. Accessibility text sizes replace the tab bar with a section selector.

The photo menu keeps library, camera, Files and paste together. An import belongs to the selected draft. A changed route or privacy session invalidates the import. The user can inspect thumbnails, change their order and zoom in before sending. Generated examples in Images only fill the editable prompt.

The live halo uses two light paths on a tilted ellipse. The timing stays local to the drawn layer, and the composer and transcript do not redraw with the clock. Continuous motion stops when a view is inactive or the phone enters Low Power Mode. The same motion setting controls the entry transitions on photo tiles, Explore and Images.

Motion follows a specific change. Users can switch sections, open a drawer, reveal image options or confirm an action. Direct drags follow the finger, and the drawer settles without a bounce. Reduce Motion removes press scaling and panel travel. A streaming reply should never animate every word or pull someone away from an earlier passage.

Permuse has no hosted account, no shared relay, no provider marketplace, and no automatic cross-provider routing. Discovery is scoped to the saved provider URL, and the route is pinned per conversation so a model change never silently changes where old context is sent.
