# Filter Only

Filter Only is a native macOS workbench for filtering photos, animations, documents and movies you open or drop into the window. Images and model inference stay on your Mac. It starts without network access, model downloads, browser extensions or system configuration.

**[Download Filter Only for Apple silicon](https://github.com/pmeir99/Filter-Only/releases/latest/download/Filter-Only.zip)** · [Release results](https://github.com/pmeir99/Filter-Only/releases) · [Feature guide](docs/features.md) · [Format and model reference](docs/reference.md)

## Use the app

1. Unzip the release, move **Filter Only** to Applications and open it. The minimum version is macOS 14. Personal builds are ad-hoc signed. macOS may require approval in System Settings → Privacy & Security on the first launch.
2. Click **Open files** (⌘O) or drop local files. One file opens in a large detail view. Multiple files open in an ordered gallery with up to four scans in flight. Imported tiles stay covered, including clear results. Click a finished tile to inspect it, then use **Imported files** in the toolbar to return. Open **Filter settings → Filters** to choose **NSFW Block**, **Skin only** or **Entire person**, the people model and the treatment.
3. Select a result. Press and hold **Show original** or **Option–O** on a photo to compare it with the filtered preview. Releasing the control restores the filtered frame. Fully blocked still previews stay covered. On any movie, including one flagged by NSFW Block, click **Show original** to play the imported file. Click **Show filtered** to switch back. Changing files or leaving the window ends original playback. Use the left and right arrows or the previous/next buttons to move between results. Click the centered **Play** button on a movie, GIF, animated WebP or APNG to watch the filtered result inside the app. Animated images preserve individual frame delays and support pause and replay. **Save filtered copy** exports the entire result. Clear files keep their original bytes unless fast video filtration converts the frame rate. A failed scan withholds the export.
4. Use **Inspect frame trace** to step through the models, timings and evidence for each frame or page. **Save filtered copy** and **Export full JSON report** save the output and diagnostics. The report records app build, Mac model, OS, thresholds, settings, per-stage milliseconds, model invocations, decisions and normalized bounding boxes. Frame and file times overlap with the model times. At launch the app warms every bundled detector and classifier, one at a time. Browsing the file picker pauses new warm-up steps. A prediction already in progress can finish. Each workflow card, the inspector and the timing chart show **Input to output**. The clock starts when that run receives the file and includes any remaining wait for an active warm-up step. The file total includes snapshot, decoding, inference, preview, rendering and encoding. It ends before the UI draws the result.

5. Open **Compare workflows** below a result. Each card runs on the same imported file. Choose a **Model** directly on the card or select **Configured filter** for the complete pipeline. Add a card with **Add workflow** and adjust its settings using **… → Configure**. Click **Run all**, then click a card’s result to inspect its output. **Chart** compares measured time, masked frames or fully blocked frames. Cards scroll sideways and stay available for this session.

## Frame and person protection

- **NSFW Block** defaults to on. A bundled five-class MobileNetV2 checks the whole frame at 224 × 224. A borderline first score gets a second full-frame check in a mirrored orientation. If its combined explicit, illustrated-adult and suggestive score reaches the configured threshold, every pixel becomes opaque black. This also covers transparent pixels, withholds an original poster for that preview and skips person and skin inference. Turning the toggle off skips the adult model. The inspector reports the score, time and count of fully covered frames.
- **Skin only** masks detected face and body skin, including visible hands, feet and neck. It follows the skin contour and keeps holes between fingers. **Entire person** masks the detected person including clothing. **Also mask isolated skin** catches exposed skin outside a detected person. Blur, pixelation and solid paint apply to regional masks. **Extended silhouette** covers each detected region with a rounded shape that fills gaps around the body. It also covers the outline of transparent cutouts. Choose it under **Mask → Geometry** for blur, pixelation or solid paint. Extra margin remains adjustable.
- **People model** offers YOLO26 Nano, Small, Medium, Large and Extra Large, plus the existing Vision and proxy reference profiles. Nano is the default. Select a larger model for more detailed segmentation. During filtering only the chosen YOLO runs. The warmed model instances stay available for switching profiles, which uses more memory. The skin-only path uses its own segmentation model.

**Person details (Beta)** is off by default. Under **Filter settings → Filters**, turn on **Estimate age group and appearance**. The inspector and frame trace show an apparent age group (Child or Adult) and the model’s appearance label (Male or Female) for each detected person. Either result can be Unknown. The labels are informational. The same masking rules apply in both settings.

Each retained video frame, animation frame and PDF page uses the same rules. Classifiers can miss small or unusual content and can flag ordinary images. The release benchmark compares the adult check, Nano inference and end-to-end times with the switch on and off. [Verified measurements](docs/benchmarks.md)

## Video Filters (Beta)

Open **Filter settings → Video Filters (Beta)** and turn on **Fast video filtration**. A 60 fps movie becomes 30 fps and a 120 fps movie becomes 30 fps. Lower-rate movies keep their timing. Slow sections in variable-rate footage keep their natural holds. Fast mode is off by default and applies to the next scan.

Every frame in the filtered copy passes the enabled adult check and, when it clears that check, the selected regional detectors. A brief appearance between output ticks disappears from the exported movie. Even a completely clear high-rate result exports the converted MOV. The original file remains available for a full-rate pass.

During a movie scan the progress bar shows the current stage, percentage of the visual timeline processed, processed and total video time, and inspected and dropped frames. Longer scans also show an estimated time remaining for filtering. Decoding, replaying an already-clear prefix, finalizing the encoder and saving audio have their own progress states. Single movies show progress at the bottom of the window. Batch movies show it on their gallery cards.

Select a movie and choose **Compare full rate and fast** to run both modes on the same snapshot. Select either result in the sidebar to see elapsed time, inspected and dropped frames, and model timings. **Sample tests → Run all samples** includes 60 fps, 120 fps and variable-rate controls. [Video pipeline and tuning experiments](docs/video.md) · [Release measurements](docs/benchmarks.md)

## Sample tests and benchmarks

**Sample tests → Run all samples** includes NASA portraits, a hand close-up, multiple people, a thumbnail, an EXIF-rotated photo, warm-colored merchandise, transparency, SVG and compressed SVGZ artwork, a photo embedded in SVG, multi-frame files, a two-page PDF and common web-video formats. The gallery includes progressive and fragmented H.264 MP4, an MPEG-TS segment, VP8, VP9 and AV1 WebM, a small looping GIF, animated WebP and a short filmed flower clip from MDN’s HTML video example. The gallery also includes ordinary labeled adult and childhood portraits and adult-only museum figure studies in still and moving formats. Protected gallery thumbnails require a verified fully blocked preview. Streaming samples are local files with the data needed to play them offline. **Run samples** opens a gallery of the entire offline sample set immediately. Up to four files filter together, including samples below the fold. Ordinary tiles display the filtered thumbnail. Adult-study tiles stay covered when NSFW Block is off. Click a finished tile for its inspector or select **Sample gallery** in the sidebar to return. The batch keeps running while you inspect a result. Each tile shows the decision and flags any mismatch.

**Compare filters on samples** runs the same eight still images twice per profile. It reports median and p95 end-to-end times, misses, false masks and processing failures. The second pass reuses loaded models. A first pass in an existing session can already be warm. Every test performs real inference. The interactive comparison normally uses resident models. The packaged benchmark runs in a separate process. After the comparison, the **Use** button selects the profile with the most correct decisions, then the fewest misses, then the lowest repeat-pass median on your Mac. Each release publishes the same measurements from its build Mac. [Latest verified measurements](docs/benchmarks.md) [Recognition and benchmark methodology](docs/recognition.md)

## Updates

Download Filter-Only.zip once from the private Releases page and install it in Applications. In **Settings → Updates**, save a fine-grained GitHub token restricted to this repository with Contents read access. Subsequent version checks and configuration refreshes use Keychain. The updater verifies the release Mac’s Ed25519 signature, SHA-256, size, bundle identity and version before replacement. A failed launch restores the previous version.

Choose **Refresh configuration** to fetch the small declarative [filter configuration](Configuration/filter.json) on its own. Optionally check at launch. Higher revisions within supported bounds are saved atomically for subsequent scans. The current scan keeps its original settings. An offline launch uses the last valid configuration or the bundled default. Threshold changes require only a configuration revision. Changes to Swift, model weights and codecs ship through a verified app release. [Update behavior and binary-delta options](docs/updates.md)

## Build and verify

On an Apple silicon Mac with the macOS 26 SDK or newer, Xcode command line tools and Python 3.12, create a virtual environment, install `Tools/requirements.txt`, and run `bash build.sh`. Build-time downloads are pinned by SHA-256. The app bundles its compiled models, sample files, SVG rasterizer, FFmpeg 9.1 local codecs and update verifier. To run the same end-to-end checks as CI, use:

```sh
"dist/Filter Only.app/Contents/MacOS/FilterOnly" --verify dist/diagnostics
```

Main builds run on the registered self-hosted macOS ARM64 runner. The Mac tests and signs the exact archive with its persistent release key. The publisher uploads the verified files to a draft, publishes it under Releases, and checks the authenticated latest-release endpoint. [Build runs](https://github.com/pmeir99/Filter-Only/actions/workflows/build.yml)

[Sample credits and model notices](Licenses) · [Original proxy implementation](https://github.com/pmeir99/Mac-Proxy-Filter)

Paste a copied image or Finder file with ⌘V, Control-V or **Edit → Paste image or file**. Image bytes go through the normal offline import path. The inspector lists the wall-time breakdown directly below **Input to output**. Choose a workflow card’s result to see its breakdown. Model operations may overlap and are listed separately.

Under **Filter settings → Diagnostics**, enable resource logging or export the retained JSON Lines records. Once per second the app samples its process and active codec/update helpers. The log also records helper starts/exits, per-frame model and stage times, completed file timing, and URLSession transfer counts. Segments rotate on disk at 1,000,000,000 bytes total. Turning logging off retains earlier records for export. GPU observations are raw task counters where supplied by macOS. Core ML does not expose exact per-model GPU or Neural Engine utilization here. Network metrics cover instrumented URLSession transactions, including redirects, and omit helper network traffic. Samples may miss short-lived resource peaks.

In Settings → Recognition, **Automatically choose photo models** enables on-device MobileCLIP routing for configured filters. A result shows its winning style description and chosen detector. Disable automatic selection to pin a people model, or select a single model in a workflow. Batch imports share the model and run up to four files concurrently.
