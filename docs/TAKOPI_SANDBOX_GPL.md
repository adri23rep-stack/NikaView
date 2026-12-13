# Takopi experimental sandbox engine — licensing and installation

**EXPERIMENTAL. Do not publish an IPA as an MIT-only build.**

This branch combines the original **GPL-3.0-or-later** source code from:

- `forcequitOS/worse_query` (`worse_query.m` and `.h`) — Copyright (C) 2026 Taj C.
- `lostfnm/hotd0g` (`Hotd0gShim.m` and `.h`) — Copyright (C) 2026 Simon Münch.
- `kolbicz/WQFiles` (`WQHexViewerHelpers.h`) — WQ Files, GPL-3.0. Imported verbatim as a portable, bounded hex offset parser; the browser's search, sorting, favorites, recents and metadata UI are separate Takopi implementations inspired by WQ Files.

Sources:
https://github.com/forcequitOS/worse_query
https://github.com/lostfnm/hotd0g
https://github.com/kolbicz/WQFiles

The original exploit files preserve their copyright and GPL notices. The `WQHexViewerHelpers.h` header is copied from the GPL-3.0 WQ Files repository, with its original source comments intact. The WQ Files attribution appears in Takopi under **Archivos del iPhone → Acceso avanzado → Créditos y licencias**. The
Takopi integration bridge, UI, and build configuration for this experiment are
not represented as MIT-only. **Distribution of the combined executable
requires compliance with GPL-3.0-or-later**, making its corresponding source
code available under compatible terms. Takopi's pre-existing MIT components
retain their copyright and MIT notices.

## Runtime limits

- Not all system folders can be read or modified; mobile-owned paths are the
  meaningful targets for hotd0g. Root-owned files are still restricted.
- The iOS 27 hotd0g route may require a FileProvider carrier and a valid
  application identity, depending on the installed signature and environment.
- worse_query requires a valid, dedicated app group in the *actual installed
  signing profile*. An unsigned guest IPA in LiveContainer does **not** gain
  host entitlements simply because its project declares them.
- Do **not** enter SideStore or LiveContainer's App Group. The unmodified
  worse_query PoC temporarily replaces Library/Caches inside the group.
- Sandbox grants and FileProvider behavior must be verified on device before
  claiming the engine works on an iPhone.
- No SSH, WebDAV, daemon, automatic write, or background modification is enabled.
- Read/browse operations do not mutate files. Mutating operations are initiated
  by a user's specific UI action and create a local backup where applicable.
- Keep the release workflow on main only. Do not publish this experiment before
  entitlement/device/compatibility and GPL review.
