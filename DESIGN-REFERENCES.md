# Design references and original decisions

Permuse borrows interaction conventions from established AI chat products while using its own name, mark, copy, palette, and component geometry. These references were read on 2026-12-12:

- [ChatGPT on the App Store](https://apps.apple.com/us/app/chatgpt/id6448311069) — official listing, iPhone screenshot sources include `1_iPhone.jpg`, `2_iPhone.jpg`, `3_iPhone.jpg`, and `4_iPhone.jpg`.
- [Claude by Anthropic on the App Store](https://apps.apple.com/us/app/claude-by-anthropic/id6473753684) — official listing, iPhone screenshot sources include `US.png`, `Voice_Mode.png`, `Tools.png`, and `Build_App.png`.
- [Grok on the App Store](https://apps.apple.com/us/app/grok/id6670324846) — official listing, iPhone screenshot sources include `Grok_SS2_(App Store).jpg`, `Grok_SS3_(App Store).jpg`, `Grok_SS4_(App Store).jpg`, and `Grok_SS5_(App Store).jpg`.

## How these references were used

The official listing metadata and iPhone screenshot sources above were retrieved. The contact sheet did not render in the available image viewer; no pixel-level inspection, measurements, or verified screenshot comparisons are claimed. No Apple listing images or reference-app assets ship in Permuse.

The design brief translated the three references into choices a person can inspect in Permuse: keep the chat transcript central (ChatGPT reference), favor readable text over controls (Claude reference), and provide a direct dark entry screen (Grok reference). These are design goals, not claims about a particular screenshot. Our implementation adds a visible provider/model route, a graphite and paper palette, an original page-fold mark, and a waiting signal that stops at the first token.

## Deliberate differences

The supplied 1.8.0 iPhone build and its corresponding source define the current design baseline. The workspace keeps Chat, Images, Explore, Library and Providers inside a searchable side drawer. The graphite canvas, translucent composer, serif welcome title, original seal and sage accent work together across those screens. On iOS 26 the native Liquid Glass tab bar is used. Earlier iOS versions use the material dock and the large-text section picker. The 1.9 work keeps these screens and navigation while adding image attachments to the existing chat composer.

Motion belongs to a change a person can point to: switch sections, open a drawer, reveal image options or confirm an action. Direct drags follow the finger, and the drawer settles without a bounce. Reduce Motion removes press scaling and panel travel. A streaming reply should never animate every word or pull someone away from an earlier passage.

Permuse has no hosted account, no shared relay, no provider marketplace, and no automatic cross-provider routing. Discovery is scoped to the saved provider URL, and the route is pinned per conversation so a model change never silently changes where old context is sent.
