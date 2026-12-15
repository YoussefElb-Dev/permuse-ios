# Export an iOS build for TestFlight or the App Store

From a clean Git checkout on a Mac, run the following command, replacing the example with your 10-character Apple Developer Team ID:

```bash
bash scripts/package-signed.sh --team-id ABCDE12345
```

Use Xcode 26.2 (the CI toolchain), with its iOS SDK selected for command-line builds, plus Git and Python 3.9+. The script downloads checksum-pinned XcodeGen and Xcode resolves the Swift package dependency. Sign in to Xcode with an Apple Developer Program team authorized to sign and distribute the app. Keep signing identities and private keys in the local Keychain; do not put credentials or profiles in the checkout or CI.

The team needs the explicit App IDs **app.permuse.iphone** and **app.permuse.iphone.share**. Assign the **group.app.permuse.iphone** App Group to both in Certificates, Identifiers & Profiles. Both targets use the same entitlements file; the shared inbox opens this exact group. If Xcode cannot provision either ID or group, resolve ownership and permissions first. Setting the team alone cannot transfer an identifier.

Xcode may contact Apple to create or refresh signing assets. The command archives the Release scheme for a generic iOS device and exports an App Store Connect IPA locally. It **does not upload**. On success it prints the IPA path. The archive, export options, IPA, SHA-256 checksum and build record (commit, team, Xcode) are in a new directory under `build/signed/`. A failed run may leave partial output; look for the final verified-export message.

**What is verified:** Both packaging commands reject staged, unstaged and non-ignored untracked changes. They compare the source ZIP's paths and blob contents to the selected commit and generate the project from that ZIP in a fresh directory. This excludes stale generated projects and ignored local files. The signed command unpacks the exported IPA, checks both bundle IDs and versions, and uses codesign to verify the app and extension signatures. For each bundle it checks profile expiration, distribution restrictions, team, application identifier and authorization for the signed App Group. Apple still needs to validate and process the build.

**Version:** This candidate is **1.9.0 (10)**; the app and share extension inherit the same version. Export does not renumber it. Check that the build number is unused in App Store Connect; for another upload, increment the shared `CURRENT_PROJECT_VERSION` in `project.yml` and commit before rebuilding.

**Unsigned delivery:** Run `bash scripts/package.sh` from the clean checkout on macOS for the unsigned IPA, corresponding source ZIP, build record and checksums in `dist/`. CI also attaches these files to a passing pull-request run for the tested commit, without signing or publishing a release. See [sideloading](SIDeloading.md) for personal signing. Deliver the App Store distribution IPA through Apple.

**Offline smoke check:** Run `python scripts/test_packaging.py -v` on Windows (Python 3.9+ and Git for Windows), or use `python3` on macOS. It exercises argument and dirty-tree rejection, parses the export options, and tests profile and group checks with synthetic data. It cannot establish that your team can provision or export this app.

**Before release:** Run app and UI tests on the Mac. Use a physical iPhone to test sharing into the inbox, permission prompts, Keychain/lock behavior and a live provider. In App Store Connect, confirm the app record, agreements, roles and unused build number. Separately validate and upload the chosen build when authorized; wait for processing, resolve export compliance and complete TestFlight testing (including beta review if required). App Store release also needs privacy disclosures and policy URL, support URL, screenshots, age rating, review information and Apple approval.
