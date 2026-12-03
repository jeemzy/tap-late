# Native iPhone app

The native app is separate from the PC-hosted website. It provides a screenshot AppIntent, single-image Photos import, manual screenshot stitching, LiveContainer handoff, Vision OCR, Apple Fast Chinese-to-English translation, native Liquid Glass controls, and a persistent processing queue. It does not need the PC after installation.

## Install with SideStore

On your iPhone, open **SideStore → Browse → Sources → +** and paste the [tap-late source URL](https://raw.githubusercontent.com/jeemzy/tap-late/codex/ios-stage1/sidestore.json). Add the source, then choose **tap-late → Get**. The current release requires iOS 27.0 or later.

For test builds, add the [tap-late Nightly source](https://raw.githubusercontent.com/jeemzy/tap-late/codex/ios-stage1/sidestore-nightly.json) through the same Sources screen. Its pink and yellow icon identifies the feed. These builds use SideStore’s stable update track, so the default update settings work. Both sources install the same tap-late app.

Publish each unsigned IPA to a versioned GitHub Release. Put production releases in `sidestore.json` and test prereleases in `sidestore-nightly.json`. In the chosen feed, prepend the build to the stable track and the legacy `versions` list, then update the app-level download URL. Use the IPA’s short version, build number, minimum OS, byte count and SHA-256 digest.

## Install or update from Windows

1. In GitHub Actions, run **iOS** on the native branch with **build_device** enabled. Download **tap-late-unsigned** from that run and extract its ZIP to get `tap-late-unsigned.ipa`.
2. Connect and unlock the iPhone. Import that IPA into your existing Windows iloader and use the account/team you normally sign apps with. iloader handles signing and provisioning locally; do not put Apple credentials or signing keys in this repository or GitHub Actions.
3. Complete the normal device trust/Developer Mode prompts if iOS requests them, then launch **tap-late**.
4. Open **Settings → Prepare offline translation** in tap-late and allow Apple's Chinese/English language download. Once prepared, Apple Fast translates on-device without an internet connection.

For an update, use the same effective bundle identifier and signing identity/team and install over the existing app. The build's bundle identifier is `com.jeemzy.taplate`; record the effective identifier if iloader changes it. Changing identity or uninstalling can affect access to stored data. Settings includes a harmless secure-storage check for validating the installation/update path; it is not an API credential.

GitHub builds an unsigned **device** app, not a simulator app. iloader supplies the device signature. A successful build does not prove installation, AppIntent indexing, or offline translation on your phone; those checks require the physical iPhone.

## Live translation

For continuous translation, open **Live Translation** on the home screen. Choose **Near the window** and drag the floating window beside the text. The window reads below when it is high on the screen and above when it is low. **Whole screen** shows a translated miniature. Select **Start Live Translation**, approve screen sharing, then tap **Open floating window** when the preview is ready. Switch to JD once the window opens. Scrolling brings new content into the selected area. A green outer edge and black inner edge frame the translated image. If the window is briefly hidden, the last image stays visible until tracking resumes. Close the window to end capture. Live frames stay in memory and do not appear in screenshot history.

## Set up Back Tap

Create a Shortcut named **tap-late**:

1. If **Shortcut Input** contains an image, use that image. Otherwise run **Take Screenshot**.
2. Add **tap-late → Translate Screenshot** and put that image in its **Screenshot** parameter. Leave the optional engine override unset to use the app default, or choose Apple Fast or Apple High Fidelity for this capture.
3. In iPhone **Settings → Accessibility → Touch → Back Tap**, assign the Shortcut to double or triple tap.

Capture must happen **before** the tap-late action opens the app. The app action does not silently capture the previously foregrounded app. It copies the incoming image into private storage, opens its original, and returns without waiting for translation. There is no upload-to-PC or Safari step, and no Shortcuts Use Model translation step.

For a simpler Back Tap-only Shortcut, use **Take Screenshot → Translate Screenshot**. The supplied-input branch is useful for other Shortcut callers. This guide describes manual setup; the repository does not promise an automatically signed `.shortcut` download.

### Back Tap inside LiveContainer

Launch the tap-late guest once to create `Documents/Translate Inbox`. In LiveContainer, hold **tap-late**, choose the intended container if asked, then choose **Add to Home Screen → Copy Launch URL**. Keep the inbox and launch URL pointed at that same container. [LiveContainer launch URL guide](https://livecontainer.github.io/docs/guides/add-to-home-screen#method-2-launch-url-shortcut)

1. In tap-late, open **Back Tap in LiveContainer**, paste the copied launch URL, and tap **Copy Shortcut URL prefix**.
2. In Shortcuts, add **Take Screenshot**. Add **Current Date**, then **Format Date** with Custom format `yyyyMMdd-HHmmss-SSS`. Add **Random Number** from 1 to 999999999.
3. Add **Text** containing `[Formatted Date]-[Random Number]`, inserting both magic variables. Use this same Text output as the capture token in the next steps.
4. Add **Set Name** with the screenshot as input. Use `capture-[token].png`, inserting the token and including the extension once.
5. Add **Save File** with the renamed screenshot as input. Turn off **Ask Where to Save** and choose the guest’s **Documents → Translate Inbox**. For a private guest this is typically **On My iPhone → LiveContainer → Data → Application → [guest folder] → Documents → Translate Inbox**. Leave **Overwrite If File Exists** off.
6. Add **Text** containing `taplate://import?capture=[token]`, with the same token. Pass it to **Base64 Encode** with line breaks set to **None**, then pass the encoded output to **URL Encode**.
7. Add **Text**, paste the Shortcut URL prefix from step 1, and append the **URL Encode** result directly after it. Pass this final text to **Open URLs**. Test it once with tap-late closed and again while its viewer is open. In **Settings → Accessibility → Touch → Back Tap**, assign the Shortcut to Double Tap or Triple Tap.

An existing Shortcut with a bare LiveContainer launch URL still uses inbox polling. The capture argument lets tap-late request that specific file and report if it never appears.

tap-late reads completed images from the inbox on launch, on return, and while it stays open. Each unique filename creates its own Session. The app removes the inbox copy once its Session is saved. To send an existing image, select one in **Photos** or **Files**, tap **Share → LiveContainer → tap-late**, and choose the intended guest if offered. If a cloud item fails to open, download it to the iPhone and share it again.

## Stitch screenshots

Choose **Stitch screenshots** on the home screen and select two to twelve images of a scrolling page. The review starts in pick order. Use **Edit** to drag or remove items, or use **Auto-sort** to propose the visual order. Inspect the joins before tapping **Stitch & translate**.

Open a join preview to adjust where either screenshot ends or starts, then tap **Use this join**. Choose **Edge to edge** to keep both original edges. If neighboring crops remove the entire middle image, adjust either of the joins around it. The finished page opens at screen width from the top. It keeps zoom, Original, translation and tap-to-inspect, and appears once in History.

## Read and recover a translation

- The original opens immediately. Queued, reading, translating, download-needed, empty, and failed states explain progress.
- Pinch and pan natively. Use the layers control for original/translated view. Tap a text region for selectable original/full translation and copy controls in the details island. Zoom small text areas before tapping if necessary.
- The translated view wraps English within its control or paragraph. Verified selector items can move into extra rows with their icons. Tap a region for its full translation, including regions whose originals stay visible when there is too little space. The Original view keeps the source layout. Choose **Translate again** to apply paragraph translation to older captures.
- Every capture is saved; work runs in capture order. The newest original opens immediately while earlier captures finish. History shows the status of unfinished captures; **Open last screenshot** returns to the latest one.
- First results can appear progressively. **Retry unfinished regions** keeps completed work and recognized geometry. **Translate again** starts a replacement, keeping the previous complete result visible until the replacement succeeds.
- Leaving the app does not guarantee background completion. Work is checkpointed and resumed when you return. An unavailable engine never automatically switches to another provider.

## Prices, history, and retranslation

Tap a price region and choose **Convert price**. For an unmarked number, choose **Convert amount**, select its source currency, and confirm. Each occurrence has its own choice. The island shows CNY, PLN, USD and EUR with the ECB publication date. Change currency opens a draft, Cancel discards it, and Hide conversion keeps the choice for next time. The first successful rate fetch needs internet. Subsequent conversions can use the last saved snapshot offline.

History groups consecutive captures until a gap of at least ten minutes. Tap a thumbnail row to reopen the original and its saved translation. Swipe a row to delete one screenshot, or use the group trash button to delete the whole burst. On launch or foreground return the app removes each group 24 hours after its latest submission. Reopening or translating again keeps the original deadline. This retention policy also applies to existing native captures when updating. Images and metadata stay in private storage excluded from backups.

Use **More → Translate again → Apple High Fidelity** to request a new translation of the saved Vision regions. The prior complete translation remains visible until the replacement succeeds. Fast and High Fidelity are on-device strategy preferences. High Fidelity prefers Apple Intelligence. Apple selects the available model for the phone and language pair. **Settings → Future captures** sets the default for later Photos and Shortcut imports. A viewer selection or explicit Shortcut override applies only to that Session.

## Build and verification

Pushes to the native branch and relevant pull requests run the Swift package's Session tests on Ubuntu. To use a macOS runner, dispatch **iOS** and enable the job you need. **build_device** packages an IPA for iloader. **run_simulator_tests** runs native integration and UI tests on **iPhone 17 Pro Max, iOS 27.2** and uploads **simulator-verification**. The Mac jobs pin Xcode 27.2 and verify the XcodeGen 2.47.0 archive digest.

Run the core suite on Linux or macOS with `swift test --package-path ios`. For a local Xcode build, generate the Xcode project with the pinned generator before building the TapLate scheme.

From Windows or Ubuntu, you can also use [MobAI ios-builder's Git-only trigger](https://github.com/MobAI-App/ios-builder#triggering-from-git-only). Run this from the native checkout with a fresh name for each build:

```sh
git push origin HEAD:refs/tags/ios-build/my-build
```

GitHub compiles the tagged commit on macOS and attaches **tap-late-unsigned** to the **iOS Build ios-build/my-build** run. The tag runs the Linux core suite and one Mac packaging job. It does not run the Xcode simulator suite. This route needs Git write access to the repository and uses the existing workflow and iloader signing process. Use the workflow's manual **build_device** option when you prefer to build a branch without a tag.

UI automation uses an explicitly labeled deterministic screenshot fixture in Debug only. The Release IPA contains no fake engine or fixture activation path. Simulator UI fixtures test layout and interaction, not Apple translation accuracy. Real-device checks cover cold/warm Shortcut handoff, secure storage across updates, offline model readiness, translation correctness and timing, and interruption recovery.

## Run checks on an iPhone from Windows

Install the device IPA with iloader. Connect and unlock the iPhone, accept the normal trust prompt if it appears, and select the phone under **Local Devices** in [MobAI](https://mobai.run/devices). Use **Start Bridge** and follow MobAI's local Apple signing flow if prompted. Once the bridge is running, MobAI can launch tap-late and drive the viewer, Photos import, and onscreen Shortcuts checks without a GitHub runner. Trigger the physical Back Tap gesture by hand. Use a synthetic or non-sensitive screenshot for repeatable checks.

## Live simulator from Windows

The optional **iOS live preview** workflow builds a separate unsigned simulator `.app.zip` and verifies the pinned MobAI CLI's sharing command. Regular pushes do not open a remote session. The device IPA and existing XCTest regressions remain in the **iOS** workflow.

To enable interactive use, install [MobAI for Windows](https://mobai.run/download), sign in, create an API key under **Account → API Keys**, and save it as the repository Actions secret **MOBAI_API_KEY**. Use GitHub's secret form or `gh secret set MOBAI_API_KEY`; never put the key in source or chat. Run **iOS live preview** against the desired native branch with **share_simulator** enabled. The **iPhone 17 Pro Max / iOS 27.2** simulator appears in MobAI's **CI Devices** as **tap-late native preview**; choose **Open the device**. Keep its bridge running while testing. **Stop Bridge** releases the hosted device and requires a fresh workflow session to reconnect. Release it when finished; the session expires after 10 minutes of inactivity and the job has a 35-minute hard limit.

The preview opens the full-resolution synthetic fixture for zoom, selection and navigation checks. It is a Debug build with a deterministic preview engine, not evidence of translation accuracy or physical-device timing. Use the Release IPA on the iPhone for those checks. Simulator availability does not require a local macOS VM or Apple signing keys.

[MobAI's Builder documentation](https://github.com/MobAI-App/ios-builder#quick-start) describes simulator sharing as free with an account on MobAI 3.0+. Its [agent interface](https://github.com/MobAI-App/mobai-mcp) requires the desktop app running locally. No paid plan, global agent configuration, or automatic app registration is created by this repository workflow.
