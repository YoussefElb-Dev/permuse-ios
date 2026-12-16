# Build and install Permuse on iPhone

## Build and download with GitHub Actions

1. Create a GitHub repository with `main` as the default branch. If starting with this local folder, create an empty remote repository. Check **Settings → Actions → General** and make sure Actions is enabled and the official `actions/checkout` and `actions/upload-artifact` actions are allowed. The workflow uses a GitHub-hosted macOS runner and read-only repository contents access. No repository secrets or Apple credentials are required.
2. Commit the finished app source, tests, `project.yml`, `scripts/` and `.github/workflows/contracts.yml`. For a folder without Git history, the following commands initialize it and push the first commit. Replace `OWNER` and `REPOSITORY` with your own names. Review the staged files before committing and leave out credentials, personal photos, and build outputs. If this is already a checkout, use its existing remote and branch setup.

   ```sh
   git init -b main
   git add .
   git diff --cached --name-only
   git commit -m "Prepare Permuse iPhone build"
   git remote add origin https://github.com/OWNER/REPOSITORY.git
   git push -u origin main
   ```

3. After you configure GitHub and push the source to `main` tomorrow, the push starts **Actions → Build Permuse for iPhone**. To run it manually after the workflow appears on the default branch, select **Actions → Build Permuse for iPhone → Run workflow**, choose `main`, and confirm. The job runs core and simulator tests, archives for iPhoneOS with signing disabled, and verifies the IPA, source ZIP, and checksums. Pull requests run the same validation but upload no artifacts.
4. Open the successful run for your commit. In **Artifacts**, download `permuse-release-<full-commit-sha>` and extract the outer artifact ZIP. You should find `Permuse-1.0.0-unsigned.ipa`, `Permuse-1.0.0-source.zip`, `SHA256SUMS` and `BUILD.txt`. The package artifact is retained for 30 days. The workflow does not create a GitHub Release. If there is no package artifact, check the event type and the failed step's log.
5. Check the `git=` line in `BUILD.txt` against the run's commit. Verify both files from the extracted directory **before signing**. On macOS, run `shasum -a 256 -c SHA256SUMS`. On Windows PowerShell, run the following and compare each hash with the entry for that filename.

   ```powershell
   Get-Content -LiteralPath .\SHA256SUMS
   Get-FileHash -Algorithm SHA256 -LiteralPath .\Permuse-1.0.0-unsigned.ipa,.\Permuse-1.0.0-source.zip | Format-List Path,Hash
   ```

## Install and check on your iPhone

**Conversation history, provider profiles, and sent JPEGs are excluded from iPhone backups.** Sent JPEGs, profiles, and transcripts use protected local storage. They will not automatically return when you restore or replace your phone. Provider keys are stored separately in device-only Keychain and do not migrate either. Keep original photos and needed records separately. Images and prompts already sent are governed by the selected provider’s data policy.

1. Use an iPhone running iOS 17 or later. The unsigned arm64 IPA cannot be installed by tapping it in Files. Connect and unlock your iPhone, then open a trusted local signing tool such as Sideloadly. Select your device and `Permuse-1.0.0-unsigned.ipa`.
2. Sign and install locally using your own Apple account or team and a bundle identifier it can provision. Use the same team and identifier for updates. Signing changes the IPA's hash. If prompted, enable **Settings → Privacy & Security → Developer Mode**, restart, and trust the developer app under **Settings → General → VPN & Device Management**. Re-sign when the provisioning profile expires.
3. In **Permuse → Providers**, configure your endpoint and explicitly select a chat model. Test text first. For images, select a vision-capable model and start a new conversation. Try one non-sensitive image from **Photos**, one from **Files**, and a follow-up with no new attachment. The provider receives the earlier images again in that follow-up. Test an image-only message as well.

The build and fixture tests need no device or live provider account. Local signing, installation and a live vision request require separate checks on your hardware. See [STATUS.md](STATUS.md) for what remains unverified.
