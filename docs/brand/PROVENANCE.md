# Orihon brand production record

The owner selected the illustrated cracked-O and flat Orihon wordmark concept on 2026-11-26. The accepted image is [approved-reference.png](approved-reference.png), a 1774 × 887 PNG preserved byte for byte. SHA-256 `b9820d47812aab82875249f73423a5d23d3c600511b87e582dfe1cd4cf6aa0f3`.

## Image generation

The concept was generated with Codex's built-in `image_gen` tool using two reference images in this order, with `transparent_background=false`. The tool reported neither a model revision nor a seed. The prompt and references explain the design and support further exploration. The approved PNG preserves the exact result.

1. **Gemi app icon**, the reference for depth, printed ink and paper texture. Repository `perpetual-s/Gemi`, commit `3f1a721369d4add779eb2fea4486c91d5ce9d3c4`, path `Gemi/Gemi/Assets.xcassets/AppIcon.appiconset/gemi-icon-resize-2.png`. SHA-256 `de2a427c8599a1e077254f99cde93556d54b51efd3dcdc14f2fbc99636156f87`.
2. **Orihon lettering study**, the reference for title case and the original diagonal opening. This image was a WebKit render of an exploratory CSS lettering study. Its design role was limited to those ideas. SHA-256 `4ca91d735482d40ae0f29848698c3c884db53b1d1599609c6db27dadbc7fc5b0`. [Exact input image](provenance/orihon-lettering-study.png)

### Prompt sent to the image tool

```text
Use case: logo-brand. Asset type: one polished landscape concept proof for an iPhone manga reader's identity, with a dimensional App Icon and its companion wordmark. Image 1 (Gemi): style reference only, use the black ink, visible depth and two or three exposed paper layers, assertive perspective, restrained printed halftone shadow, and economical graphic shapes. Image 2 (Orihon): design seed only; retain “Orihon” with a capital O and retain the single short diagonal crack crossing the ring near one o'clock. The new draft should significantly refine the typographic shape and make the icon a tactile illustrated 3D object.

Layout: two elements side by side on a clean nearly-white background, occupying most of a wide landscape canvas with ample outer margins, centered on a common horizontal optical axis. At left, a single square warm-white app icon tile with gently rounded corners and a subtle stroke defining its outer edge. At right, the wordmark “Orihon” in pure black, drawn flat, straight on, a strong silhouette with expertly spaced, compact editorial lettering, around one and a half times as wide as the tile. No titles, captions, other previews or text.

Icon: a bold, immediately readable uppercase O with a gently squared oval counter, made of a few thick layers of warm-white cut paper book board outlined in deep black. It is tilted slightly clockwise and viewed obliquely from just above, like a custom letterpress stamp made from book pages. Keep the broad light face dominant. A substantial black extruded side is clearly visible at the lower right, with one or two crisp light page edges. The aperture cuts through to the light tile behind it. In the upper-right shoulder, one small, sharply resolved diagonal split goes through the entire stroke to the aperture, with a single tiny step at the outer end and dark inner cut faces that suggest a folded page edge. The rest of the O is structurally continuous, and the seam stays obviously open even at thumbnail size. Allow the lower-right base to cast a small clustered halftone shadow made of crisp black dots. Icon silhouette fills about 75 percent of the tile. Think vintage black-ink manga printing, digitally drawn with confident thick contours and deliberately sparse stipple. Flat faces, tangible thickness, no polished plastic or glossy metal, no color accents, no extra objects. No literal book sign, pen, other letters, multiple cracks, chipping, shattering, grunge or soft gradients.

Wordmark: spell exactly “Orihon” (O-r-i-h-o-n), title case. Carry the same gently squared O outline and a single neat diagonal opening at the same one o'clock position. Refine the lower-case letters into distinctive and expertly balanced custom forms: short r shoulder, card-cut straight terminals, rounded h/n arches, squarish lowercase o, tucked letter spacing, substantial but optically corrected weights. Keep the lowercase readable and quiet, give the capital O its own character. Punchy black on warm white; reserve perspective and halftone for the app icon. It should look like finished brand design for a small book imprint and an iPhone manga reader.
```

## Vector and PNG production

The vector masters were derived from the approved PNG. A luminance mask isolated the ink and dot shadow. Connected regions isolated the paper faces and layer highlights so that the background and the opening in the O could remain transparent. VTracer 0.6.15 traced the masks as SVG curves. The ink, paper faces and tile use solid colors. The tile shape was redrawn as an SVG rounded rectangle from the proportions of the reference. The flat monogram was isolated from the first letter of the wordmark. CairoSVG 2.9.1 rendered the transparent PNGs from those paths.

The exported SVGs were checked for embedded rasters and required fonts, and the PNGs for alpha and unclipped artwork. The rounded tile was inspected at 32 px and 60 px in a desktop preview. Device home-screen verification belongs to app integration.

## README banner

[orihon-banner-white.png](orihon-banner-white.png) was supplied by the owner on 2026-11-28 to stand at the top of the repository's READMEs, with the instruction to keep the ivory image, [approved-reference.png](approved-reference.png), as the production original. It is kept here byte for byte. SHA-256 `f068dea26713b0f7b8bf5a92cbf78bdf0c428d367e07000187f2c6984dd6f479`.

What the file itself shows (measured 2026-11-28): 1774 × 887 pixels, the approved reference's size, opaque RGB; the same composition, the rounded tile at left and the wordmark at right; a ground of pure white `#FFFFFF` (76.9% of the pixels) where the reference's ground is ivory, about `#FEFBF6`; and otherwise the normalized colours of the vector assets, ink `#0B0A09`, tile `#FBF5EB` and paper `#FDF7ED`, where the reference has the generated image's unnormalized tones. So it reads as the vector tile and wordmark set on white in the reference's layout. The steps that produced it were not recorded with the file.
