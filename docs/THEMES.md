# Lookout colour themes

Native macOS appearance is bundled for Light and Dark. Lookout can import the built-in palettes from a local copy of [Rex by Superlogical](https://www.superlogical.com/rex). Lookout has no affiliation with Superlogical.

The reference install was Rex 1.0.0, build 2275, bundle identifier `com.superlogical.rex`. It contains 41 built-in palettes, with 14 Light and 27 Dark. Its resource is at `/Applications/Rex.app/Contents/Resources/SuperUI_SuperDesignTokens.bundle/Contents/Resources/themes.json` when installed in Applications.

To import it, open **Settings → Appearance → Choose Theme File…** and select the catalogue. The chooser opens at the installed resource folder when available. You can also use Command–Shift–G to navigate to a local copy. Lookout stores the normalised palettes in its local preferences. Rex can be removed afterwards. The import replaces the previous imported collection. Remove Imported Themes returns selections that depend on the collection to Native.

## Source and adaptation

The Rex resource supplies stable IDs, appearance classifications, terminal palettes, interface semantic tokens, sRGB CSS equivalents and Display P3 components. Lookout uses the interface equivalents for canvas, sidebar, pane, raised surfaces, content, accent, focused borders, controls and selection. The importer uses the published sRGB values as a set and falls back to tagged Display P3 components if the sRGB set is incomplete. It keeps the published names and scopes source identifiers to the Rex import.

Lookout derives a subtle accent tint for the gradient and adjusts text and focus colours against the displayed surfaces where contrast needs improvement. Repository and diff status colours continue to use Lookout’s semantic styles. Increase Contrast adopts native surfaces and Reduce Transparency suppresses gradients. The gallery uses Lookout repository previews.

Lookout does not distribute the Rex resource, extracted colour tables or Rex artwork. The public [Rex documentation](https://www.superlogical.com/rex/docs/reference/mac-settings) describes theme use and import. We did not find a redistribution grant for the built-in collection. Screenshots showing an imported catalogue and the complete source inventory are local review material.

## Migration

A previously stored single theme becomes the starting selection for both modes, retaining the existing colours for each. The legacy entries are Native, Cinder, Fern, Tidal, Amethyst, Carbon, Graphite, Ember, Phosphor, Glacier and Ultraviolet. Each maps to the same identifier for both modes. A non-Native legacy choice remains visible in its collection while selected. Lookout never silently replaces it with an imported palette. Missing or unrecognised selections fall back to Native in the affected mode. The appearance mode, gradient preference and unrelated settings are preserved.
