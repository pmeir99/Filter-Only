# Working on Filter Only

Keep the GitHub documentation current in the same change as the app. Update README.md for changes to controls, configuration, installation, updates and compatibility. Update docs/recognition.md for changes to models, performance methodology and known limitations. Run `python3 Tools/docs.py` after changing the asset manifest, tuning defaults, supported-media table or runner labels. Update sample labels and coverage tests alongside the behavior they exercise.

Keep this repository an imported-media app. It must work offline after installation. Restrict network requests to the explicit update paths. Keep a failed or partially decoded file distinguishable from a clear result. Run native verification through the first-available Apple silicon runner workflow. Publish only its tested archive.

For every completed app update, promote the verified changes to main, follow the release workflow through publication, and check the same GitHub latest-release endpoint used by the in-app updater for the new version and its required assets. A verification-branch build is an intermediate step. Follow any explicit request to keep a change unreleased.
