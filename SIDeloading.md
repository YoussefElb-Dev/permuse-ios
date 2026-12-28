# Install on your iPhone (iOS 17 or later)

The release is a generic **iPhoneOS arm64 device build**, not a Simulator app. An unsigned IPA cannot be installed just by opening it in Files.

1. Download the `Permuse-2.4.1-unsigned.ipa` from the successful GitHub Actions artifact and its accompanying `SHA256SUMS`, or use the matching delivery files. Compare the SHA-256 **before** signing with `shasum -a 256 Permuse-2.4.1-unsigned.ipa` (macOS) or `Get-FileHash .\Permuse-2.4.1-unsigned.ipa -Algorithm SHA256` (PowerShell).
2. On your computer, open a trusted personal signing tool such as Sideloadly, USB-connect and unlock your iPhone, and trust the computer if prompted. Choose the iPhone and the downloaded **IPA**, not the source ZIP.
3. Sign with your own Apple account/team and start installation. Let the signer use a bundle identifier that your team can provision. Keep the same team and identifier for updates. Signing changes the file hash; never give your Apple or provider credentials to this repository or its CI.
4. If prompted on the phone, enable **Settings → Privacy & Security → Developer Mode**, restart, and trust your developer app under **Settings → General → VPN & Device Management** if shown. With a free Personal Team you typically need to re-sign every seven days; your actual signing profile controls expiry.
5. Open **Permuse → Providers → OpenAI API** (or **NVIDIA NIM** or **Custom provider**). Enter your provider key *in the app*, save, and select a chat model. If discovery is unavailable, enter the exact model ID. Start a new conversation and send a short message. The selected provider receives that conversation; Permuse has no backend relay.

Physical installation and live provider access need your hardware and account. Passing simulator tests and a verified device archive do not prove either one.

Keep and sign **PermuseShare.appex** and **PermuseWidgets.appex** alongside the app to retain sharing and widgets. Provision the same App Group (default group.app.permuse.iphone) for the app and its Share extension. The widget extension does not use the App Group. If your signing team needs a unique group ID, change it in SharedInbox.swift and Permuse.entitlements before building. Signers that strip extensions or App Groups cannot deliver shared drafts.
