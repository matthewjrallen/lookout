# Lookout colour themes

Lookout includes Native and ten original families. Each custom family has an independent sRGB Light and Dark definition. Ember Coast draws visual inspiration from the warm dark and coastal light pairing in [Cinder Peak and Coastal Linen](https://t3themes.com/themes/cinder-peak-coastal-linen/). Lookout uses its own colours and preview artwork and has no affiliation with the reference project.

## Catalogue

| Family | Light background / surface / text / accent | Dark background / surface / text / accent |
|---|---|---|
| Ember Coast | #F8F3E8 · #FFFCF5 · #393E43 · #247D83 | #1C1517 · #302225 · #EAD7D0 · #FF795B |
| Cobalt Current | #EEF4FF · #FFFFFF · #233653 · #245BC7 | #101827 · #1B2B44 · #E1EBFF · #5595FF |
| Crimson Signal | #FFF0F3 · #FFFAFB · #522631 · #C82D4F | #201317 · #382027 · #F7DEE3 · #FF5278 |
| Verdant Circuit | #EDF9F0 · #FAFFFB · #214636 · #16804C | #101D18 · #1B3327 · #DBF4E5 · #48E59A |
| Violet Frequency | #F4EEFF · #FDFBFF · #3E2A5D · #793DCC | #181326 · #2C2244 · #EEE4FF · #B68AFF |
| Solar Flare | #FFF8DF · #FFFEF6 · #50421F · #8A6500 | #201C10 · #352D18 · #F9EDC9 · #FFD447 |
| Amber Relay | #FFF2E5 · #FFFCF8 · #593921 · #B7520E | #231910 · #38291C · #FFE6D2 · #FF9A45 |
| Tidal Drift | #E9F9F9 · #FAFFFF · #21454C · #087D82 | #101F24 · #19343B · #D9F6F6 · #35D9D0 |
| Rose Voltage | #FDEFF8 · #FFFAFD · #532C49 · #B52A83 | #231525 · #3C2540 · #FFE1F2 · #F778CE |
| Graphite Zero | #F0F2F5 · #FCFDFE · #303743 · #526174 | #15171B · #252930 · #E4E8EE · #C3CEDD |

The supplied seeds define the visible canvas, raised surface, primary text and accent. Supporting surfaces blend those seeds in sRGB. Text, focus, interactive outlines and Git status inks have independent contrast checks. Gradient stops stay close to the original canvas. Glyphs and text continue to distinguish Git states in monochrome palettes. Native and Increase Contrast use system surfaces. Reduce Transparency disables gradients.

## Gallery

[Light palettes](releases/screenshots/0.5.3-gallery-light.jpg) · [Dark palettes](releases/screenshots/0.5.3-gallery-dark.jpg) · [Appearance settings](releases/screenshots/0.5.3-appearance.png)

## Migration

Lookout reads saved identifiers from its preferences. Selections from 0.5.2 use the source identifiers shown below without reading any theme files. Earlier built-in IDs use the same migration table. A differing pair enables separate Light and Dark selections. Unknown IDs fall back to Native for that mode. The appearance mode and gradient setting carry forward. Lookout removes only its obsolete cached palette data. The original files and unrelated preferences stay untouched.

| New family | Earlier built-in IDs | Previously imported IDs (after `rex/`) |
|---|---|---|
| Ember Coast | cinder, ember | cinder-peak, coastal-linen, charcoal-atelier |
| Cobalt Current | glacier | alpine-milk, cobalt-foundry, ink-meridian, ivory-gallery, merino-dark, merino-light, midnight-tundra, porcelain-morning |
| Crimson Signal | — | newsprint-fog, oxblood-library, static-noir |
| Verdant Circuit | fern, phosphor | glacier-mint, juniper-smoke, misty-forest, moss-cathedral, orchard-breeze, phosphor-archive, polar-aurora |
| Violet Frequency | amethyst, ultraviolet | lavender-postcard, velvet-dusk, whitby-bay |
| Solar Flare | — | buttercream-diner, cathode-amber, saffron-nightfall, sunlit-parchment |
| Amber Relay | — | ember-hollow, peach-veranda, roasted-umber, sonoran-dusk, terracotta-noon |
| Tidal Drift | tidal | abyssal-trench, basalt-shore, petrol-lagoon |
| Rose Voltage | — | heliotrope-haze, neon-arcade, nocturne-rose |
| Graphite Zero | carbon, graphite | silver-point-dark, silver-point-light |
| Native | native or an unknown identifier | Unknown identifier |
