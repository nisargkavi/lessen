<picture>
  <source media="(prefers-color-scheme: dark)" srcset="web/public/brand/fold-wordmark-white.svg">
  <img alt="Lessen" src="web/public/brand/fold-wordmark-black.svg" width="200">
</picture>

# Lessen Video

Lessen is a small Mac app for those times when a video is too big to send. Drop it into the window and Lessen saves a smaller MP4 right next to the original. Everything happens on your Mac, and the original stays untouched.

<img src="docs/lessen-video.png" alt="Lessen Video in light mode, with its rainbow bubble and video drop area" width="560">

## Using Lessen

Drop in a video or click **Choose files**. You can add several at once, or keep dropping files in while Lessen works through the list. A file like `Holiday.mov` becomes `Holiday-optimized.mp4`.

**Balanced** is a good place to start. It keeps the original resolution and uses HEVC. Pick **Smallest** if you’re happy to go down to 1080p, or **Plays anywhere** for an H.264 copy that works with more players.

<img src="docs/media/quality-presets.png" alt="Quality menu with Balanced, Smallest, and Plays anywhere presets" width="340">

If you’re trying to fit an upload limit, set a **Target size**. The limit applies to each video. Lessen may lower the resolution to get there. If it can’t make a smaller copy within the limit, it tells you and moves on.

<img src="docs/media/target-size.png" alt="Target size menu with Auto, preset file sizes, and a custom size option" width="420">

When a video is ready, click **Compare** and drag the divider to see how the copy looks next to the original. Click **Show in Finder** when you’re ready to grab it. You can also start from Finder by selecting videos and choosing **Optimize Video** from the right-click menu, under **Services** if needed.

Lessen handles common formats like MOV, MP4, and M4V. The smaller copy is meant for sharing. Keep the original if you need HDR, transparency, subtitles, chapters, separate audio tracks, or source metadata.

## Sample video

[Download a video compressed with Lessen](docs/media/optimized-sample.mp4) (MP4, 20.7 MB).

## Get Lessen

[Use Lessen in your browser](https://nisargkavi.github.io/lessen/) to compress a video on your device. The web version needs a browser with compatible video encoding support. It exports MP4 when supported and can fall back to WebM.

Lessen runs on macOS 15 or later. You can [build it from source](#build-from-source). Signed downloads will be listed on [GitHub Releases](https://github.com/nisargkavi/lessen/releases).

### Build from source

Open [VideoOptimizer.xcodeproj](VideoOptimizer.xcodeproj) in Xcode 26 or later. Select the **Lessen Video** scheme and **My Mac**, then press **⌘R** to run or **⌘U** to test.

You can also use the Apple Command Line Tools with Swift 6.2 or later. From the project folder, run:

```sh
./Scripts/build.sh
open "build/Lessen Video.app"
./Scripts/test.sh
```

## Contributing

If a video gives you trouble, [open an issue](https://github.com/nisargkavi/lessen/issues) with your macOS version, video format, and the settings you used. A short sample helps if you have one you can share publicly.

The interface uses SwiftUI and AppKit, AVFoundation handles the video, and Metal draws the bubble. If you’re working on a pull request, run the tests above before sending it over.

Signing and packaging are covered in the [release guide](docs/RELEASING.md). The [web app](web/) lives alongside the Mac project. Run `npm ci` and `npm run dev` from `web/` to develop it locally. The supplied SVGs and PNG are in [Brand assets](web/public/brand/).

## License

Lessen Video’s source code is available under the [MIT License](LICENSE).
