# Filter Only

Filter Only is a native macOS workbench for filtering photos, animations, documents and movies you open or drop into the window. Images and model inference stay on your Mac. It starts without network access, model downloads, browser extensions or system configuration.

**[Download Filter Only for Apple silicon](https://github.com/pmeir99/Filter-Only/releases/latest/download/Filter-Only.zip)** · [Release results](https://github.com/pmeir99/Filter-Only/releases) · [Feature guide](docs/features.md) · [Format and model reference](docs/reference.md)

## Use the app

1. Unzip the release, move **Filter Only** to Applications and open it. The minimum version is macOS 14. Personal builds are ad-hoc signed. macOS may require approval in System Settings → Privacy & Security on the first launch.
2. Click **Open files** (⌘O) or drop local files. One file opens in a large detail view. Multiple files open in an ordered gallery with up to four scans in flight. Imported tiles stay covered, including clear results. Click a finished tile to inspect it, then use **Imported files** in the toolbar to return. The default scans for both people and exposed skin. **Filter settings** lets you select a person profile, filter only people or skin, and choose solid paint, Gaussian blur or pixelation. Choose silhouettes or rectangles, a paint color, blur strength, block size and extra margin.
3. Select a result. **Show original** (⌥O) compares the same frame in place. Click again to restore the filtered view. Leaving the result or deactivating the window restores the filtered view. **Clear** means every inspected frame passed. Clear files keep their original bytes unless fast video filtration converts the frame rate. **Masked** offers a new filtered file. **Failed** reports the error and withholds the export. The input file stays intact. **Run again with current settings** reprocesses the same snapshot so you can compare treatments without reimporting. For an animation, PDF or movie the preview selects the first masked frame when available. **Open filtered file** opens the full result.
4. Use **Inspect frame trace** to step through the models, timings and evidence for each frame or page. **Save filtered copy** and **Export full JSON report** save the output and diagnostics. The report records app build, Mac model, OS, thresholds, settings, per-stage milliseconds, model invocations, decisions and normalized bounding boxes. Frame and file times overlap with the model times. The app warms its selected models at launch. Any remaining warm-up wait is timed if you open a file immediately. The file total includes snapshot, decoding, inference, preview, rendering and encoding. It ends before the UI draws the result.

## Video Filters (Beta)

Open **Filter settings → Video Filters (Beta)** and turn on **Fast video filtration**. A 60 fps movie becomes 30 fps and a 120 fps movie becomes 30 fps. Lower-rate movies keep their timing. Slow sections in variable-rate footage keep their natural holds. Fast mode is off by default and applies to the next scan.

Every frame in the filtered copy goes through the selected people and skin detectors. A brief appearance between output ticks disappears from the exported movie. Even a completely clear high-rate result exports the converted MOV. The original file remains available for a full-rate pass.

During a movie scan the progress bar shows the current stage, percentage of the visual timeline processed, processed and total video time, and inspected and dropped frames. Longer scans also show an estimated time remaining for filtering. Decoding, replaying an already-clear prefix, finalizing the encoder and saving audio have their own progress states. Single movies show progress at the bottom of the window. Batch movies show it on their gallery cards.

Select a movie and choose **Compare full rate and fast** to run both modes on the same snapshot. Select either result in the sidebar to see elapsed time, inspected and dropped frames, and model timings. **Sample tests → Run all samples** includes 60 fps, 120 fps and variable-rate controls. [Video pipeline and tuning experiments](docs/video.md) · [Release measurements](docs/benchmarks.md)

## Sample tests and benchmarks

**Sample tests → Run all samples** includes NASA portraits, a hand close-up, multiple people, a thumbnail, an EXIF-rotated photo, warm-colored merchandise, transparency, SVG and compressed SVGZ artwork, a photo embedded in SVG, multi-frame files, a two-page PDF and MP4 and WebM movies with audio. **Run samples** opens a gallery of the entire offline sample set immediately. Up to four files filter together. Every tile fills with its filtered thumbnail, including samples below the fold. Click a finished tile for its inspector or select **Sample gallery** in the sidebar to return. The batch keeps running while you inspect a result. Each tile shows the decision and flags any mismatch.

**Compare filters on samples** runs the same eight still images twice per profile. It reports median and p95 end-to-end times, misses, false masks and processing failures. The second pass reuses loaded models. A first pass in an existing session can already be warm. Every test performs real inference. For cold-start comparisons, launch a fresh app. After the comparison, the **Use** button selects the profile with the most correct decisions, then the fewest misses, then the lowest repeat-pass median on your Mac. Each release publishes the same measurements from its build Mac. [Latest verified measurements](docs/benchmarks.md) [Recognition and benchmark methodology](docs/recognition.md)

## Updates

Choose **Check for app updates** in the application menu or **Filter settings → Updates → Check app version**. The installed app downloads the tested release, checks the published size and SHA-256, verifies the GitHub Actions signing identity against a bundled trust root, validates the macOS signature and app version, and swaps the app on the same volume. A failed launch restores the previous version. The first installation is manual.

Choose **Refresh configuration** to fetch the small declarative [filter configuration](Configuration/filter.json) on its own. Optionally check at launch. Higher revisions within supported bounds are saved atomically for subsequent scans. The current scan keeps its original settings. An offline launch uses the last valid configuration or the bundled default. Threshold changes require only a configuration revision. Changes to Swift, model weights and codecs ship through a verified app release. [Update behavior and binary-delta options](docs/updates.md)

## Build and verify

On an Apple silicon Mac with Xcode command line tools and Python 3.12, create a virtual environment, install `Tools/requirements.txt`, and run `bash build.sh`. Build-time downloads are pinned by SHA-256. The app bundles its compiled models, sample files, SVG rasterizer, FFmpeg 9.1 local codecs and update verifier. To run the same end-to-end checks as CI, use:

```sh
"dist/Filter Only.app/Contents/MacOS/FilterOnly" --verify dist/diagnostics
```

On a code push to main, GitHub requests independent Apple silicon runs. The first runner to acquire the atomic claim cancels its siblings before checkout and compilation. The coordinator also cancels late-arriving runs. The winner builds and tests the relocated release ZIP. Only the coordinator's publishing job attests and releases that archive. Code pushed to a `verify/` branch runs the same native checks and retains its ZIP as an Actions artifact. Publishing is restricted to main. Configuration and documentation edits can ship independently. [Build runs](https://github.com/pmeir99/Filter-Only/actions/workflows/build.yml)

[Sample credits and model notices](Licenses) · [Original proxy implementation](https://github.com/pmeir99/Mac-Proxy-Filter)
