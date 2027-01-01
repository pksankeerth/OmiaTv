# FLOX Development & Multi-Platform Release Rules

ENV: Windows. Always use cmd /c for shell commands so processes terminate cleanly and send EOF.

1. **One-Task Isolation:**
   - Resolve bugs or implement enhancements strictly ONE AT A TIME.
   - Never modify unrelated modules or move to the next task until the current change is tested and confirmed.
   - Always read target files from disk before editing.
   - On Windows, run `cmd /c flutter analyze --no-pub --no-fatal-infos > analyze.log 2>&1` (with `BypassSandbox: true`) before pushing to verify zero errors/warnings, then delete `analyze.log`; skip `flutter test` locally on Windows (let GitHub Actions run tests and builds on push).

2. **Mandatory Version Bump Policy (Every Change):**
   - Every single bug fix, enhancement, or update MUST increment the app version (`MAJOR.MINOR.PATCH+BUILD`):
     - **Bug fix / Polish (`PATCH` 0–25):** Increment `PATCH` + `BUILD` (e.g., `1.6.1+108` -> `1.6.2+109` -> ... -> `1.6.25+132`). Once `PATCH` reaches `25`, roll over to the next `MINOR` (`1.7.0+133`, resetting `PATCH` to `0`) while continuing to increment `BUILD`.
     - **Enhancement / Feature:** Increment `MINOR` (reset `PATCH` to `0`) + `BUILD` (e.g., `1.6.1+108` -> `1.7.0+109`).
     - **Major update:** Increment `MAJOR` (reset `MINOR.PATCH` to `0.0`) + `BUILD` (e.g., `1.7.0+109` -> `2.0.0+110`).
   - Keep all 5 version references strictly synchronized on every bump so every platform reflects the new version:
     1. `pubspec.yaml` (`version:`)
     2. `lib/changelog_data.dart` (add a clear entry describing the fix/update)
     3. The `About` screen / version constants (`lib/flox_version_service.dart`)
     4. `version.json` (used by the cross-platform OTA updater on Android, Web, and Windows)
     5. `web/version.json` (synced into `build/web/version.json` for Web & CI builds)

3. **Multi-Platform Build & OTA Update Rollout (Android, Web, Windows):**
   - Whenever a bug fix or feature is completed, ensure the updated version is built and pushed to all active platforms (currently **Android / Fire TV** and **Web**, plus **Windows** when applicable):
     - **Web (`build/web`):** Rebuild the web bundle (`flutter build web`) and ensure `version.json` and web assets are updated/deployed so web users receive the new version immediately.
     - **Android / Fire TV (`192.168.88.4:5555`):** Build the updated Android APK (`flutter build apk`) and update `version.json` so the in-app startup OTA updater detects the new release. When running on the local Windows host, deploy non-destructively via `adb install -r` (never run continuous `logcat` commands that hang sessions).
     - **Windows:** Keep Windows build targets compatible so desktop builds reflect the same version.

4. **Safe-Release & Rollback Policy:**
   - Tag every user-verified release as `baseline-vX.Y.Z+N` (and keep a local backup APK in `D:\flox_backups\`) before starting new work.
   - Deliver new features in small incremental waves rather than large rewrites.
   - Leave verified modules (Firebase Cloud Sync, My Media `2:3` grid & Discovery filters, Settings modal focus trap, and startup update banner `Later` button) untouched unless explicitly targeted.
   - Wrap shell commands with `cmd /c` on Windows, run `cmd /c flutter analyze --no-pub --no-fatal-infos > analyze.log 2>&1` to verify zero errors/warnings (and delete `analyze.log`), skip `flutter test` locally, and push to `origin/main` so GitHub Actions runs tests and builds.
   - If a release fails verification, restore cleanly with `git revert --no-commit <last_good_tag>..HEAD` and bump the version forward so GitHub Releases stays monotonic.

5. **Official Brand Identity Rule:**
   - Official public app name is **OmiaTV** (domain: omiahub.com / https://tv.omiahub.com). Do NOT revert user-facing UI text, anti-scam notices, Android/Web titles, or GitHub Release names back to FLOX or FloxTV.

6. **No Third-Party App Names Rule:**
   - Do NOT reference third-party app names anywhere in user-facing UI, copy, changelog entries, or documentation.

7. **Cache Hygiene (Do NOT wipe all cache on exit):**
   - Never clear persistent metadata, poster/image, EPG, or user-state caches when the app exits. Instead: (1) purge only temporary playback/buffer/download files on exit, (2) enforce bounded LRU size limits/TTL eviction for image and API caches, and (3) expose a manual "Clear Cache" action in Settings.

8. **Universal Back/Left Contract:**
   - D-pad `Left` only moves focus horizontally within the current screen/modal (or dismisses an open modal when on the left edge) and never pops the route.
   - `Back` / `←` pops one level only: open overlay/modal -> top bar / `←` button -> previous screen via `Navigator.maybePop(context)`.
   - Only the explicit `⌂` Home icon jumps straight to Home.
   - Always use `Navigator.push` for screen-to-screen navigation so back stack history stays intact.

## Immutable UI Standard: Top-First D-Pad Focus & `#00D4FF` Cursor (Never Remove or Override)
Whenever creating, editing, refactoring, or modifying ANY screen, tab, modal, dialog, dropdown, or form in OmiaTV:
1. **Top-First Landing (Mandatory):** Initial D-pad focus must ALWAYS land on the **top-most, left-most primary interactive control** (requested via `WidgetsBinding.instance.addPostFrameCallback((_) => firstFocusNode.requestFocus())`). NEVER leave `autofocus: true` on bottom submit/action buttons (`Add Playlist`, `Sign In & Pull`, `Save`, `Close`, etc.).
2. **High-Contrast Aurora Cyan Cursor (`#00D4FF`):**
   - **Buttons, Tabs, Sidebar/Rail Items, Topic Pills & Header Actions:** Solid Aurora Cyan (`#00D4FF`) inner pill with **double-ring halo** (`2.5px` `#050B14` dark navy gap + `2px` solid `#00D4FF` outer ring + soft `#00D4FF` glow), and **mandatory inverted dark navy/black content (`#06121E`, `FontWeight.w700`)** enforced via `DefaultTextStyle.merge` + `IconTheme.merge` with **no hardcoded `Colors.white` / light text inside focusable labels** when focused.
   - **Poster Cards & Large Media Tiles:** Keep artwork visible (no solid fill over posters) with a **`3.5px` solid `#00D4FF` border**, bright outer glow, and `1.04` scale lift.
   - **Unfocused State:** Subdued dark surface, muted thin border, and light text so only **one** bright glowing control draws the eye at a time.
3. **Deterministic Directional Traversal:** Wrap multi-section screens and modals in `FocusTraversalGroup(policy: OrderedTraversalPolicy())` with explicit `NumericFocusOrder` so **Up / Down / Left / Right** follow visual reading order cleanly, `Scrollable.ensureVisible(...)` keeps focused items in view, and **Back** closes dialogs/restores focus without trapping.
4. **Fire TV / D-Pad Text Input Rule (Click-to-Edit):** Every `TextField`, `TextFormField`, or search bar in OmiaTV must behave like a standard focusable button during D-pad navigation. It must remain keyboard-locked (`readOnly: true`, inner `canRequestFocus: false`, `autofocus: false`) when highlighted/hovered. The Fire OS keyboard may **only** open after the user explicitly presses **OK / Select / Enter**. Pressing **Done**, **Enter**, **Back**, or single-line **Up / Down** must hide the keyboard (`unfocus()` + `TextInput.hide`) and return focus to the outer button container so directional navigation never gets trapped. Reuse `TvClickToEditField` (`lib/widgets/tv_click_to_edit_field.dart`) or `FloxSearchBar` (`lib/widgets/flox_search_bar.dart`) for all TV inputs.
5. **No Regressions Allowed:** No screen update, feature addition, or bug fix may weaken, remove, or bypass these four rules.

## Strict Change Isolation Rules (Permanent)
1. **Explicit Allowlist Only:** Every task prompt names the exact files allowed to be edited (plus the 5 version files). Refuse to modify any unlisted file without asking first.
2. **Freeze Core Shared Hubs:** Never edit `lib/tv_focus.dart` (in=42), `lib/profile_storage.dart` (in=36), `lib/iptv_ingestion.dart` (in=35), `lib/flox_typography.dart` (in=32), `lib/settings_theme_store.dart` (in=20), or `lib/services/flox_nav_shell.dart` (in=17) during feature/bug fixes unless explicitly targeted.
3. **Protect Overloaded State/UI Files:** When editing `lib/settings_screen.dart` (8,418 lines) or `lib/addons_screen.dart` (2,949 lines), never alter `FloxSettingsStore`, `IptvPlaylistSource`, or `AddonsRegistry` contracts/signatures—only touch the specific UI section requested.
4. **Scope Dual-Screen God Files:**
   - `lib/details_screen.dart`: Edit **either** `FloxDetailsScreen` (lines ~521–6625) **or** `FloxChooseSourceScreen` (lines ~6976–10140), never both in one wave.
   - `lib/vod_screen.dart`: Edit **either** `FloxVodScreen` (lines ~28–2805) **or** `FloxVodDetailsScreen` (lines ~2806–3942), never both in one wave.
5. **Ignore Dead Files:** Do not edit `lib/movies_screen.dart`, `lib/series_screen.dart`, `lib/my_media_screen.dart`, `lib/widgets/flox_iptv_app_rail.dart`, or `lib/widgets/flox_recordings_screen.dart` unless asked to delete them.
6. **Per-Feature File Map:**
   - **Sidebar / Drawer:** `lib/services/flox_nav_shell.dart`, `lib/widgets/flox_aurora_preview_pane.dart`
   - **Explore Tabs:** `lib/explore_screen.dart` (keep `search_screen.dart` / `discover_screen.dart` separate)
   - **Live TV:** `lib/iptv_screen.dart`
   - **IPTV Movies/Series Accordion:** `lib/vod_screen.dart` (`FloxVodScreen` only)
   - **Details (TMDB):** `lib/details_screen.dart` (`FloxDetailsScreen` only)
   - **Sources Priority / Picker:** `lib/playback_provider_service.dart`, `lib/details_screen.dart` (`FloxChooseSourceScreen` only), `lib/services/hybrid_source_engine.dart`
   - **SportsHub / Verifier:** `lib/sports_hub_screen.dart`, `lib/sports_match_detail_screen.dart`, `lib/services/sports_stream_verifier.dart`, `lib/services/verified_sports_match_store.dart`
   - **Player / Media3:** `lib/player_screen.dart`, `lib/flox_media_engine.dart`, `android/app/src/main/kotlin/com/flox/app/flox/FloxExoPlayerBridge.kt`
7. **No Opportunistic Refactors:** Never rename `flox_` files/symbols or sweep hardcoded cyan hex colors outside the exact widget being modified. Keep `#00D4FF` (`kFloxTvFocusFill`) + `#06121E` (`kFloxTvInvertedText`) locally on touched widgets using `tv_focus.dart` constants.

## Environment & Final Verification Rules
- **ENV: Windows.** Always use `cmd /c` for shell commands so processes terminate cleanly and send EOF.
- Always bump `PATCH+1` and `BUILD+1` in `pubspec.yaml`, `lib/changelog_data.dart`, `lib/flox_version_service.dart`, `version.json`, and `web/version.json` on every update.
- At the end of every push/release task, finish with a 3-line summary:
  1. **Android/Fire TV APK Build:** Did the release build succeed, and what version/build number?
  2. **Web Deploy (Cloudflare Workers):** Did the deploy job succeed, or was it skipped/failed (and why)?
  3. **Live `version.json` Check:** What exact version does `https://tv.omiahub.com/version.json` return right now?


