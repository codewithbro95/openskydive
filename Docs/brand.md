# SkyFloe identity

**SkyFloe** (pronounced “sky flow”) is the product name. Use `skyfloe` for the
repository and lowercase slugs, and `SkyFloe` for the app, Swift module, and display
names. The bundle identifier is `org.skyfloe.desktop`.

- Primary tagline: **Computing at the speed of thought**
- Secondary tagline: **Think it, say it, done**
- Positioning: **An open-source alternative to OpenAI SkyDive**

The taglines describe an ambition, not measured performance. Describe shipping
capabilities separately from future aspirations.

## Visual language

The current logo is the supplied pale rounded tile with a blue cloud outline and
navy pointer. `Resources/mark.png` is the unchanged source asset. Use it for the
README, desktop badge, and application icon. Blue (`#608fd4`) is the UI accent;
deep ink surfaces and pale text keep the interface readable.

Regenerate `Resources/SkyFloe.icns` from the logo with AppKit and Apple's iconutil:

```sh
swift Scripts/render-brand.swift
```

Keep the logo's proportions and leave clear space around it. Use concise labels,
restrained color, and generous spacing. Do not use OpenAI's logo or imply an
official relationship. Include an independence statement in project introductions
and public release notes.
