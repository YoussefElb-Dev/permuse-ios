# Design references and original decisions

Permuse borrows interaction conventions from established AI chat products while using its own name, mark, copy, palette, and component geometry. These references were read on 2026-12-12:

- [ChatGPT on the App Store](https://apps.apple.com/us/app/chatgpt/id6448311069) — official listing, iPhone screenshot sources include `1_iPhone.jpg`, `2_iPhone.jpg`, `3_iPhone.jpg`, and `4_iPhone.jpg`.
- [Claude by Anthropic on the App Store](https://apps.apple.com/us/app/claude-by-anthropic/id6473753684) — official listing, iPhone screenshot sources include `US.png`, `Voice_Mode.png`, `Tools.png`, and `Build_App.png`.
- [Grok on the App Store](https://apps.apple.com/us/app/grok/id6670324846) — official listing, iPhone screenshot sources include `Grok_SS2_(App Store).jpg`, `Grok_SS3_(App Store).jpg`, `Grok_SS4_(App Store).jpg`, and `Grok_SS5_(App Store).jpg`.

## Specific inspiration observed from the listings

- The listings present the assistant through full-height phone panels, so the first Permuse view gives the conversation the whole canvas and keeps setup actions close to the empty state.
- ChatGPT’s listing uses a focused chat surface with compact action chrome; Permuse keeps the same focus but makes the provider and model line visible in the composer.
- Claude’s listing shows a calm, readable conversation and capability-oriented entry points; Permuse uses a text-first answer, selectable output, code blocks, and an explicit provider screen for capability setup.
- Grok’s listing frames the assistant as a direct entry point with a strong dark, high-contrast presentation; Permuse uses a warmer graphite and paper palette with a restrained waiting signal.
- These observations informed information hierarchy only. Permuse uses an original folded page mark, near-black `#0C0D0E` canvas, graphite panels, warm ivory text, champagne action accent, SF Symbols, and native system typography.

## Deliberate differences

Permuse has no hosted account, no shared relay, no provider marketplace, and no automatic cross-provider routing. Discovery is scoped to the saved provider URL, and the route is pinned per conversation so a model change never silently changes where old context is sent.
