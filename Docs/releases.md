# Releasing SkyFloe

The app version in `Resources/Info.plist` is the source of truth. Releases use
`vMAJOR.MINOR.PATCH` tags and matching entries in `CHANGELOG.md`. Increment the
positive integer `CFBundleVersion` for each public build. During 0.x development,
behavior and interfaces may change between releases.

## Publish an update

1. Update `CFBundleShortVersionString`, increment `CFBundleVersion`, and add a
   dated changelog entry describing actual changes and known limitations.
2. Run `python3 Scripts/release-metadata.py`, `swift test`, and
   `./Scripts/build-app.sh`. Perform the desktop checks in `CONTRIBUTING.md`.
3. Commit, push `main`, and wait for CI to pass.
4. Create an annotated tag matching the version and push it:

   ```sh
   git tag -a v0.0.2 -m "SkyFloe 0.0.2"
   git push origin v0.0.2
   ```

The **Release** workflow validates the tag against the plist and changelog, runs
unit tests, builds Apple silicon and Intel ZIPs, verifies signatures and binary
architectures, and computes SHA-256 checksums. Only after both builds succeed does
it create a draft GitHub Release, upload all four files, and publish it as latest.
Release notes come from the matching changelog section. Source archives are
provided by GitHub.

`GITHUB_TOKEN` is supplied by Actions; no personal access token or repository
secret is needed. The build jobs have read-only repository access. Only the
publishing job has `contents: write`. PR workflows do not publish releases.

## Recover from failure

Inspect the failed Actions step before retrying. Re-run the workflow or use
**Actions → Release → Run workflow** and enter an existing version tag. A failed
upload leaves a draft; a rerun uploads/replaces the assets and publishes it. Do
not move a published tag to a different commit. Fix code in a new patch version.

## Signing and updates

Public builds are ad hoc signed. They are not Developer ID signed or notarized,
so Gatekeeper may require an explicit first-launch approval. The optional local
`CODESIGN_IDENTITY` variable selects a signing identity but does not implement
notarization. Developer ID distribution would need a certificate, secure CI
credential handling, hardened runtime signing, and a notarization/stapling step.
Do not describe these builds as notarized until that is implemented and verified.

There is no auto-updater. Users install updates from GitHub Releases. Model
weights are downloaded separately through Ollama and are not release assets.

## Repository metadata

Description:

> Computing at the speed of thought. An independent, open-source OpenAI SkyDive alternative: a voice-driven macOS desktop AI agent with on-device speech and local Ollama models.

Topics: `skyfloe`, `open-skydive`, `skydive-alternative`, `openai-skydive-alternative`,
`computer-use`, `open-source-computer-use`, `real-time-ai-assistant`,
`desktop-ai-agent`, `macos`, `swift`, `swiftui`, `ollama`, `local-ai`,
`speech-recognition`, `voice-assistant`.
