# Permuse delivery status

The revised source and test cases are present, but **this revision is unverified**. There is no passing macOS run or unsigned IPA recorded for its integrated commit. The `1.0.0 (1)` bundle version alone does not identify a build. Use the current run’s commit SHA and `BUILD.txt`.

## Present in the revised source

| Area | Behavior to verify |
| --- | --- |
| Model selection | Discovery lists candidates without selecting one. A user chooses a catalog model or enters an exact ID. A refresh can clear a missing catalog selection for new chats. An existing thread keeps its original provider and model. |
| Images | Photos and Files feed the same JPEG importer. Each message accepts up to four images, at most 2,048 pixels on the longest edge and 1,000,000 bytes per JPEG. A user can send text only, images only, or both. |
| Conversation context | Later requests in the same thread include earlier completed messages and their JPEGs, including when the new message is text only. Partial assistant replies stay visible locally and are excluded from context. The encoded request limit is 16 MiB. |
| Local privacy and recovery | The protected library stores profiles, messages and sent JPEGs. Both the library and on-device recovery copies are excluded from backups. Keys use device-only, when-unlocked Keychain storage. The configured provider receives the request directly. |
| Build | The workflow runs Swift package, app-hosted and UI tests, then validates an unsigned arm64 iPhoneOS IPA and source ZIP against the checkout. Only successful packaging on a `main` push or manual run produces a downloadable package artifact. No Apple credentials or Release publication are configured. |

## Checks pending for this revision

Local checks on 2026-12-16 passed for all 22 Swift source and test files using the official Swift 6.2.3 frontend parser in Swift 5 language mode. Project and workflow YAML, asset JSON, asset file references, and the privacy plist parsed successfully. The workflow passed actionlint 1.7.12. Its simulator selector passed a command-output fixture, the source ZIP verifier passed a clean temporary Git snapshot, and the IPA verifier accepted a synthetic device fixture and rejected a simulator fixture. These checks do not establish Apple SDK typechecking, a successful build, XCTest results, a real IPA, or live-provider behavior.

- [ ] Run [Build Permuse for iPhone](.github/workflows/contracts.yml) on the integrated commit. Record the SHA, run URL, Xcode/Swift/SDK versions and selected simulator from the job log. CI prefers Xcode 16.4 and an eligible iPhone 16 Pro on iOS 18.5, with fallbacks to an available compatible iPhone and the runner-selected Xcode.
- [ ] Confirm the [core tests](Tests/Core) pass, including request encoding, context limits, explicit model selection and transport behavior. Confirm the [app-hosted tests](Tests/App) and [UI tests](Tests/UI) pass on the selected simulator. New vision and library recovery tests are fixtures and do not call a live provider.
- [ ] On a successful `main` push or manual dispatch, package verification uploads `permuse-release-<full-commit-sha>` for 30 days. Download it from that Actions run and check `BUILD.txt` and `SHA256SUMS` before local signing. It contains the unsigned IPA, source ZIP, checksums, and build metadata. Pull requests run archive and package validation but upload no artifacts. The workflow does not publish a GitHub Release.
- [ ] Sign locally and install on an iPhone. With non-sensitive sample images and a live vision-capable provider, exercise both system pickers, image-only and captioned messages, removal before send, the four-photo limit and a text-only follow-up. Reopen the thread after relaunch. Check locked-device behavior, VoiceOver and Reduce Motion on hardware. GitHub CI cannot establish these results.

## Historical evidence for earlier revisions only

The previous handoff cited [an early SwiftPM run](https://github.com/YoussefElb-Dev/permuse-ios/actions/runs/49034597121) and [a simulator run](https://github.com/YoussefElb-Dev/permuse-ios/actions/runs/49036530116). It recorded that the latter passed its then-current simulator tests and built a device archive, but packaging rejected bundle metadata. It also linked the [historical v1.0.0 release record](https://github.com/YoussefElb-Dev/permuse-ios/releases/tag/v1.0.0). Those records apply only to those revisions. Their tests, binaries, and hashes do not validate the revised source or its new image tests. They are not a passing result or release for the current commit.

For the current build procedure, see [GitHub setup, artifact download and sideloading](SIDeloading.md).
