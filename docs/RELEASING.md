# Releasing Lessen Video

The public GitHub repository hosts the Xcode project and source. GitHub Releases can also host a ready-to-run Mac app after it has been signed and notarized. You can publish the source first.

## Publish the source

1. Review the source, bundled resources, and license before the first push. Build outputs and local Xcode settings are ignored.
2. Run `./Scripts/build.sh` and `./Scripts/test.sh`.
3. Commit the project on `main` and push to `origin`. For HTTPS authentication, use [GitHub CLI](https://docs.github.com/en/get-started/git-basics/caching-your-github-credentials-in-git) or a credential manager. Keep credentials out of the remote URL.

## Build a download for GitHub Releases

You'll need Xcode and a **Developer ID Application** certificate from your Apple Developer Program team. Use Apple's [notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) for the Organizer workflow.

1. Set the version (`CFBundleShortVersionString`) and build number (`CFBundleVersion`) in [Info.plist](../VideoOptimizer/Info.plist). For the first release, use version `1.0.0` and build `1`. Commit and test the version you plan to archive.
2. Open `VideoOptimizer.xcodeproj`, select the **Lessen Video** scheme and a macOS destination, and choose **Product → Archive**.
3. In Organizer, choose **Distribute App → Direct Distribution**. If Xcode offers a custom workflow, select **Developer ID** and **Upload** for notarization. Select your team and wait for Apple to complete notarization, then export the app.
4. Check the exported app. Confirm the executable includes each architecture you plan to advertise. This project has been tested on Apple silicon.

   ```sh
   codesign --verify --strict --verbose=2 "Lessen Video.app"
   xcrun stapler validate "Lessen Video.app"
   spctl --assess --type execute --verbose=4 "Lessen Video.app"
   lipo -archs "Lessen Video.app/Contents/MacOS/Lessen Video"
   ```

5. ZIP the exported app with `ditto`, then test the ZIP on a Mac with an account or machine you did not use for development. Open the extracted app and compress a sample video.

   ```sh
   ditto -c -k --sequesterRsrc --keepParent "Lessen Video.app" "Lessen-Video-1.0.0.zip"
   ```

6. On [GitHub Releases](https://github.com/nisargkavi/lessen/releases), draft a release tagged `v1.0.0` against the commit you built. Attach `Lessen-Video-1.0.0.zip`, describe what's included, and list the minimum macOS version and supported architectures. Publish after checking the asset. GitHub also attaches its own source archives for the tag.

The command-line build script creates a locally signed app for development. Use the Organizer export for the public download.
