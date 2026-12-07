# Paint.NET 5.2 parity checklist

The reference is Paint.NET 5.2, released on 10 November 2026. Use the
[Paint.NET manual](https://paint.net/doc/latest/) for the workflow and the
[5.2 release notes](https://paint.net/roadmap.html) for version-specific changes.
Run the Mac checks described in the [README](../README.md).

| Area | Available in paint.mac | Reference comparison still needed |
| --- | --- | --- |
| Workspace | Two toolbar rows, thumbnail switching and reordering in one editor window, attached Tools, History, Layers and Colors windows, history entry icons, repeat-click undo and redo, shaded undone entries, rulers, pixel grid, zoom slider and percentage, Zoom to Selection, and pixel/inch/centimeter readouts | Compare panel layout, focus, zoom steps, ruler intervals, and selection fitting across display scales. Units are per tab and available from the View menu. paint.mac uses native symbols for history entries. Persistent tool defaults remain open. |
| Colors | Active/inactive click routing, C/X and F8 shortcuts, wheel modifiers, More/Less, default/custom palettes | Layout and interactions follow the [Colors window](https://paint.net/doc/latest/ColorsWindow.html) and [palette format](https://paint.net/doc/latest/WorkingWithPalettes.html). Default swatch values were checked against the installed Paint.NET 5.2 palette data. paint.mac uses native AppKit controls and an Application Support palette folder. |
| Drawing | Brush, pencil, eraser, bucket, seven gradient geometries, color picker, clone stamp, recolor, text, editable line/curve and shape previews, shape presets. Brush-family controls include hardness, spacing, path smoothing, pen-pressure size and selection-edge quality. Paintbrush and Eraser have eight fills. | Compare tip falloff, smoothing, fill patterns, shape rasterization, gradients and live tablet behavior. |
| Text | On-canvas text input, multiline caret, four-way move handle, live font and color controls, point and fixed DPI sizing, selection clipping, and raster commit | Core Text approximates the three DirectWrite rendering modes. Compare defaults, commit events, and glyph coverage against 5.2 with the same font and DPI. |
| Selections | Rectangle with fixed size or ratio and physical units, ellipse, lasso, magic wand, all five combination modes, invert, select all, erase, fill, clipboard outline combining, and transform handles. Move Pixels truncates pointer translation toward zero on each axis, as verified in the installed 5.2 build. It supports Bicubic and Nearest Neighbor (Antialiased) resampling. | Compare antialiased edges, fixed-size anchoring, rotation pivot, resampling and modifiers against 5.2. Wine rejected the reference Move Pixels renderer's Direct2D calls, so the two samplers have synthetic tests and still need Paint.NET pixel comparisons. |
| Documents | New Image with size and DPI, crop, resize, resampling, anchored canvas size, DPI editing, flips, 90° and 180° rotations, clipboard paste variants, flattened copy | Compare resampler output, clipboard behavior against the reference app, and large-document responsiveness. |
| Layers | Add, delete, select, visibility, opacity and blend modes, floating-point stack compositing, reorder, selection and movement to either stack end, import, duplicate, merge, flatten, layer flips, 180° rotation, and Rotate / Zoom | Compare compositions in additional ICC profiles and compare Rotate / Zoom perspective and resampling. Document storage limits are 128 layers, 256 MiB of raw layer pixels, and at most 4,096 pixels per side. Square 4K documents fit four layers. |
| Adjustments | Auto-Level, Black and White, Brightness / Contrast, Curves, Exposure, Highlights / Shadows, Hue / Saturation, Invert Alpha, Invert Colors, Levels, Posterize, Sepia, Temperature and Tint. Curves uses editable luminosity and RGB curves. Levels shows input and output histograms and supports per-channel ranges and gamma. | Compare reference formulas, spline interpolation, auto-level thresholds, parameter ranges and defaults. |
| Effects | 5.2 catalog across Artistic, Blurs, Color, Distort, Noise, Object, Photo, Render and Stylize, with selection clipping, preview, cancel, apply and repeat | Compare each filter against reference pixels and capture expected tolerances. The Mac algorithms, parameter dialogs and defaults can differ from Paint.NET. |
| Files | Layered PDN, flat bitmap import and export, Save All, macOS Open Recent and Print, encoded export preview and size, PNG bit-depth controls and text metadata, EXIF orientation, PDN resolution metadata, bitmap DPI where supported, RGB ICC preservation and assignment or conversion, native Image I/O capabilities detected at runtime | Bitmap Save/Save As, explicit indexed PNG with quantization, indexed auto-detect with transparency, GIF/DDS export settings, older PDN fixtures, HDR tone mapping, and CICP comparisons remain open. JPEG XR and non-RGB PDN profiles are unsupported. Gamma-correct resize uses encoded sampling when an ICC profile has no linearized color space. |
| System and performance | macOS document windows, native keyboard shortcuts and a per-document undo history | Add disk-backed history, large-image benchmarks, pressure and accessibility verification, recovery, and an installation check. |

Line/Curve follows the [documented handle behavior](https://paint.net/doc/latest/LineCurveTool.html)
for Straight, Spline, and Bézier. paint.mac uses a Catmull–Rom spline.
Exact spline geometry and raster coverage still need comparison against 5.2.

The [Paint.NET 5.2 reference fixtures](../Tests/reference-pixels/README.md)
verify exact output across all 1,024 pixels per case for Black and White,
Invert Colors, Posterize at four RGBA levels, three sampler pairs for Pixelate
with four-pixel cells, and Square Blur at radius two with default gamma and
radius four with Gamma Boost −0.50, +0.50, and +1. The edited layers and their
PNG exports match, including RGB bytes at alpha zero. Other options and
effects need separate captures.

The sRGB stack fixtures match all 256 pixels per mode for each of the 14 blend
modes, including RGB at alpha zero. The tests compare the composite, exported
PNG, and Copy Flattened, including a rectangular clipboard crop.

An 8-pixel opaque Paintbrush dab with antialiasing off matches every byte
in its 17 × 17 reference region. The 9-pixel hard and soft dab coverage tests
compare against the earlier Paint.NET image using centers inferred from its
alpha values. Fixed-position dabs and unsmoothed short strokes match the
captured path sampler's dab centers. Reference coverage at those fixed
positions remains unverified because Wine rejected Direct2D brush-mask rendering.

The hard-tip approximation accounts for circular edge curvature. The 9-pixel
100% hardness capture now allows an alpha RMSE of 3.7 on the 0–255 scale.

Both Move tools preserve the live aspect ratio when Shift is pressed during a
resize and keep the current size when Shift is released. The Mac integration
test exercises the side handle, undo and redo. This follows the
[5.2 release notes](https://paint.net/roadmap.html).

Motion Blur exposes Centered and all four documented edge modes. Synthetic
tests verify the direction, centering, and boundary behavior. Its sampling,
default settings, and pixel output still need comparison against 5.2.

Cut, Copy, and Copy Flattened retain the source image coordinates for Paste
and Paste into New Layer, including across documents. paint.mac shifts the
paste by the minimum amount that fits the current viewport and aligns
oversized axes to the viewport edge. Paint.NET documents viewport-relative
placement when zoomed in. Its exact partial-overlap rule still needs a
side-by-side check. [Paint.NET Edit menu](https://paint.net/doc/latest/EditMenu.html)

Shapes and Line/Curve use a hand over editing handles, a four-way cursor to
move a draft, and a curved cursor to rotate. Shapes supports a draggable
pivot and a rotation area outside its bounds. Gradient endpoints use a hand.
Move Pixels and Move Selection distinguish moves from handle drags. Zoom
uses a magnifier and fits a dragged rectangle. Cursor artwork, hover
distances, and the reference Gradient endpoint cursor still need a live
5.2 comparison.

Paint.NET 5.2 reopened and resaved a Mac-edited 8 × 6 PDN. All 144 stored
pixels across three layers, layer properties and resolution matched after
the resave. Paint.NET renumbered its EXIF entries and added software and
sRGB tags. The regression compares those tags and the retained metadata.

The Paint.NET-authored Display P3 assignment fixture preserves its original
embedded RGB ICC profile, stored pixels, and metadata through a Mac save
and reopen.

Save All processes modified tabs in sequence using their existing PDN save
behavior. Open Recent and Print use the native macOS workflows. The File
menu differs from the [Paint.NET File menu](https://paint.net/doc/latest/FileMenu.html),
including how it presents recent files and prints photos.

Save Options previews the same encoded bytes written by the export. Synthetic
PNG tests verify 32-bit RGBA, 24-bit RGB over white, opaque 4-bit indexed sRGB,
and Display P3 truecolor Auto-detect, including decoded pixels and resolution.
Image I/O can drop the base ICC profile when encoding an indexed image, so
Auto-detect uses truecolor for wide-gamut images. The 5.2 encoder’s
palette choices, compression, and handling of transparency in indexed modes
still need a reference comparison.

PNG text tests verify exact tEXt and compressed iTXt chunk retention through a
paint.mac PDN save and PNG export. paint.mac uses its own PDN metadata keys for
these chunks. Cross-application metadata retention still needs a 5.2 resave.

A 4,096 × 4,096 layered fixture saves, reopens, and exports at full dimensions.
With four layers, the offscreen first-draw benchmark on the development Mac measured
11.8 ms at 100% and 40.4 ms at Fit, with a highest sampled process footprint
of 412.4 MiB. This covers first draw at the current layer budget. Larger stacks,
long edit histories, and memory pressure still need measurement.

## BoltBait Plugin Pack

The [author's catalog](https://www.boltbait.com/pdn/) enumerates 46 commands.
paint.mac has a native implementation for each entry. The baseline archive for
comparison is [BoltBaitPack612DLLs.zip](https://www.boltbait.com/pdn/BoltBaitPack612DLLs.zip),
SHA-256 `ef48feaef0c576e5b74d548382a9381b7d6b470eb3104825166d1eec4f8518a7`.
It was staged in an isolated Wine copy of Paint.NET 5.2 build `5.200.9793.3533`.
The reference capture helper opened the synthetic input and timed out waiting
for the built-in Invert Colors operation to mark the document edited. Pixel
parity and exact control defaults remain unmeasured for the 46 commands.

The Swift tests exercise all 46 commands on repository-created synthetic
pixels. They check default rendering, changed settings, selection clipping,
alpha and RGB handling, tiling, text layout, deterministic patterns, and seam
protection. The app checks exercised Grid / Checkerboard through Apply and Undo,
Text Fun Factory through multiline entry, preview, and Cancel, and Apply Alpha
Mask through second-layer selection and preview.

| Commands | Implemented behavior | Remaining differences and checks |
| --- | --- | --- |
| Transparency | Raises or lowers per-pixel opacity. Including fully transparent pixels fills them with the secondary color when their opacity is raised. | Compare the positive and negative curves, alpha rounding, and defaults. |
| Switch Alpha to Gray | Makes an opaque grayscale mask with optional inversion. | The transformation follows the [author's description](https://boltbait.com/pdn/CodeLab/help/tutorial/image/alpha/). Compare bytes in sRGB and profiled documents. |
| Switch Gray to Alpha | Converts luminance to opacity using black or white output, multiplied by existing alpha. | Compare channel weights, inversion choices, and treatment of partially transparent input. |
| Apply Alpha Mask, Paste Alpha | Selects a second layer or reads the clipboard. Uses grayscale or alpha with invert, replace, multiply, minimum, and maximum. Clipboard supports zoom and offset. | Compare mask alignment, grayscale weights, defaults, choices, and areas beyond the clipboard image. Repeat uses the captured source image. |
| From Clipboard, From File | Tiles the image with zoom and offset using nearest-neighbor sampling. The file command opens the macOS file picker. | Additional sampling and tiling choices and exact placement from the reference are pending. Compare how transparent tiles interact with the destination. |
| Flip Horizontal, Flip Vertical | Mirrors about the selection bounds. With no selection, mirrors the active layer. | Confirm behavior for irregular and disconnected selections, particularly where a reflected sample lies outside the selection. |
| Outline Object, Drop Shadow Plus | Draws behind the active-layer pixels using an alpha-derived mask, color and opacity. Includes outline softness and shadow spread, blur and offset. | Outline uses a square maximum filter and shadow uses a box blur. Reference kernel, radius mapping and corner geometry are pending. |
| Feather Object, Object Inner Shadow, Bevel Object | Uses object alpha to soften opacity, shade inward or create directional lighting. Bevel has hard and soft edge choices. | Native approximations. Compare alpha thresholds, soft falloff, edge shape and direction. |
| Outline Selection | Uses selection geometry and can draw beyond the selection. | Compare inward/outward options, joins, antialiasing and exact contour coverage. |
| Feather Selection, Blur Selection Edge | Attenuates edge opacity or mixes neighboring image colors into the boundary. | Compare partially covered pixels, blur kernel, and extent with curved and disconnected selections. |
| Selection Inner Shadow, Bevel Selection | Derives inward shading and directional bevel from selection geometry. | Compare cutout and empty-layer behavior, hard/soft edges and strength. |
| Black and White Plus | Six grayscale methods with brightness and contrast. | Compare method list, grayscale weights, processing order and default. |
| Color Balance, Hue / Sat+ | RGB color balance by tonal range and conditional HSL changes by hue range. | Compare tonal weighting, hue selection falloff, and parameter limits. |
| Combined Adjustments, Photo Adjustments | Combined tonal and color controls in one sheet. Photo adds exposure, shadows and highlights. | Native adjustment math. Compare order, controls and reference defaults. |
| Dream | Darkens the image using a Gaussian-blurred copy. | Matches the documented [algorithm structure](https://www.boltbait.com/pdn/CodeLab/help/tutorial/image/ui/). Compare radius, blending and edge pixels. |
| Oil Paint+, Pastel | Uses neighborhood color buckets for a painted look. Adds blend for Oil Paint+ and a paper color mix for Pastel. | Texture, palette and brush behavior are approximations. |
| Gaussian Blur+ | Blurs RGB, an individual color channel, alpha, or RGBA with an original-image blend. | Compare kernel, radius and transparent-boundary behavior. |
| Sharpen Classic, Sharpen Landscape | Offers native unsharp filtering with radius and strength defaults for each command. | The legacy sharpening kernel and the landscape-specific processing still need matching. |
| Complementary Colors | Draws swatches using an artist's RYB wheel approximation and four color schemes. | Compare wheel mapping, available schemes, and reference presentation. |
| Level Horizon / Plumb Bob | Derives horizontal or vertical correction and zoom from two point coordinates. | Endpoints are entered in the effect sheet. On-canvas point placement and the guide overlay are pending. Compare transform sampling. |
| Meme Maker | Renders two captions with font, separate size controls, insets and colored outlines. | Compare wrapping, alignment and text metrics. Core Text rendering can differ with the same font. |
| Remove Dust | Replaces isolated bright or dark samples with a neighborhood median. | This approximates the published dust-removal workflow. Reference spot detection and clone-style replacement are pending. |
| Seam Carving | Removes minimum-energy seams, protects partially transparent pixels, and leaves the removed area transparent at the right or bottom. Prompts you to deselect if a selection is active. | Compare seam energy, tie-breaking, and how Repeat and crop behave on previously carved images. |
| Vignette Plus | Renders a colored radial vignette, including on a transparent layer. | Compare shape, edge mapping, and defaults. |
| Calendar Creator | Renders a localized monthly calendar with week-start and color controls. | Holiday and birthday highlighting and the reference's layout options are pending. |
| Chart / Graph | Accepts comma-separated values for bar, line and pie charts. | The spreadsheet-style data editor, richer labels and reference chart styling are pending. |
| Dimensions | Draws dimension arrows and a label with angle, length, size and color controls. | Compare placement, arrow and line styles, and font controls. |
| Flames | Renders deterministic seeded flames from the canvas edge or image luminance. | Native procedural approximation. Flame shape, noise and color controls differ. |
| Gradients | Renders HSV gradients in four directions. | Compare gradient modes, color interpolation and placement controls. |
| Grid / Checkerboard, Polygon / Stars | Draws the patterns and shapes with native color and geometry controls. | Compare cell sizing, origin, rotations, preset geometry and anti-aliased edges. |
| Edge Detect Classic | Applies a directional convolution with an angle control. | Compare response and clipping with the legacy Paint.NET filter. |
| Floyd–Steinberg Dithering | Diffuses color quantization error and preserves pixel alpha. | Compare palette, traversal, and treatment of selection boundaries. |
| Text Fun Factory | Renders multiline text with a font, solid or gradient fill, outline, shadow and positioning. | The reference's tabs, additional styling, distortion and presets are pending. |

The pack's bundled shapes and palettes are outside the implemented effect
catalog. The comparison did not add third-party binaries or graphics to the
repository. [Pack release thread](https://forums.paint.net/BoltBaitPluginPack)
