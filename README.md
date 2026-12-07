# paint.mac

paint.mac is an independent, faithful recreation of the Paint.NET editing experience on macOS. Open, edit, and save layered Paint.NET (`.pdn`) projects or export a flattened image.

Use **File → Export** to preview the encoded image and its file size. PNG export offers Auto-detect, 32-bit RGBA, and 24-bit RGB.

**View → Zoom to Selection** follows the visible selection while you move it or position a paste. **Effects → Photo → Seam Carving** works on the entire active layer and prompts you to deselect first when needed.

![paint.mac editing a layered illustration](docs/screenshot.png)

Requires macOS 13 or later, Swift, and the macOS SDK.

```sh
sh build.sh
open .build/paint.mac.app
```

paint.mac quits when you close the last image tab and its editor window.

[User guide](docs/USER_GUIDE.md) · [Paint.NET 5.2 compatibility](docs/PARITY_5_2.md) · [MIT license](LICENSE)

The Adjustments and Effects menus include native commands for the BoltBait Plugin Pack catalog. See the [BoltBait compatibility report](docs/PARITY_5_2.md#boltbait-plugin-pack) for tested behavior and remaining differences.
