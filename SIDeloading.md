# Loading the unsigned IPA

The release artifact is deliberately unsigned. It cannot install directly on an iPhone until a sideloading/signing tool provisions it with a certificate and a matching profile.

1. Download `Permuse-unsigned.ipa` from the Actions run or the local delivery file.
2. Keep the SHA-256 sidecar next to it and compare the checksum before signing.
3. Sign the IPA with your own Apple Development or sideloading certificate. A free Apple ID generally requires periodic re-signing; a paid team has its own provisioning limits.
4. Install with the sideloading tool you trust (for example, a USB signing workflow such as AltStore/SideStore, Sideloadly, or a local `ios-deploy` workflow). Follow that tool's current instructions for pairing, trust, and Developer Mode.
5. Open Permuse, enable the provider under **Providers**, then run a request.

The delivered CI build was only exercised on an iOS simulator. Physical iPhone installation, certificate provisioning, Keychain accessibility after device lock, VoiceOver, Reduce Motion, and a live provider request remain device/account checks. Never put a provider key in the repository or Actions logs.
