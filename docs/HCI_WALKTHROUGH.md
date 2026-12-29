# HybridLog 1.0.24 — HCI Walkthrough

Device: Android emulator `test_avd` (`emulator-5554`), `x86_64`, `320×640` @ `160 dpi`, Android gesture navigation, Light & Dark modes, `font_scale` `1.0` and `1.3`.

## Summary of Changes

- Default lbs and reps to the **latest entered** set (both from exercise history via `sets.last` and when adding sets in-session) instead of using the historical minimum weight or stale first-set hints.
- Replaced duplicated rest-pause display in Workout Details with indented follow-up lines (`↳ Set N: Rest 15s, then ...`) and clearer editor labels (`Rest-pause · then continue`, `Sec`, `lbs`, `Reps`).
- Fixed Steel bugs: repaired the broken `add_exercise` / `edit_exercise` tool schema (`secondary_muscles` string array & optional flag), fixed workout planning prompts misrouting to `log_workout`, trimmed Needle3 payloads to fit context limits, returned valid JSON on native errors, added instant guided help for the `"Log a workout"` chip, and added local deterministic fallbacks for workout drafts, fatigue/recovery Q&A, and split planning when Needle3 abstains or is unavailable on non-ARM CPUs.
- Hid folder deletion behind **long-press** on the folder card (with haptic feedback and confirmation dialog) and replaced the visible trash button with a `48 × 48 dp` workout-editor launch button (`Icons.playlist_play_rounded`).
- Added **`FolderWorkoutEditorScreen`**: vertical carousel of editable folder exercises matching existing card design, latest-entered set defaults, dropset/rest-pause/superset support, day picker, debounced + periodic (`15s`) + lifecycle autosave to `SharedPreferences`, Undo/Redo history stack (`50` snapshots), and atomic one-tap `Publish` into that day's `DailyWorkout`.

## Iteration 1 — Initial Launch & Steel Entry

**Screens checked:** Running & Workouts first-launch tutorial overlays, clean Workouts empty state, Steel chat composer (`light`, `320×640`).

**Findings:**
- **P2 (Existing):** First-launch `tutorial_coach_mark` `SKIP` text overlaps the top-right navigation chevron on `320×640`, and overlay headings sit close to background text. Logged as pre-existing (outside requested scope).
- **Pass:** Clean Workouts screen with `Weekly Breakdown`, `Favorites`, `Steel` pill, `Create folder` icon, and empty-state guidance render with zero crashes (`logcat` clean).
- **Pass:** Steel chat opens cleanly with 4 suggestion chips and readable composer.

## Iteration 2 — Steel Flows & Folder Gestures

**Screens checked:** Steel `"Log a workout"` chip reply, typed workout draft reply (`"Log Barbell Bench Press 135 lbs for 10 8 6m"`), `Create New Folder` dialog, `Push Day` folder card, long-press `Delete Folder?` dialog.

**Findings:**
- **P1:** Steel Send button icon rendered **black** on `#C05545` terracotta background (harsh contrast mismatch in `ThemeService.getThemeDataFor` luminance threshold).
- **P2:** Draft card detail lines used light green `#5E7D5E` (`subText`) on white (~4.4:1 borderline contrast).
- **P2:** Folder creation SnackBar contained jargon: `'Folder "Push Day" created persistently!'`.
- **P2:** `Delete Folder?` dialog `Cancel` button used raw `Colors.grey` on white.
- **Pass:** Steel returned an instant unsaved draft card (`135 lbs x 10/8/6`) with `Review in logger` button even on `x86_64` without ARM Needle3.
- **Pass:** Trash icon is completely gone from the folder card; `playlist_play` button sits cleanly in its place; long-pressing `Push Day` opens `Delete Folder?`.

## Iteration 3 — Empty Guard, Drawer Gesture, & Vertical Carousel Editor

**Screens checked:** Empty-folder SnackBar guard, exercise library drawer, `Assign to Folders` dialog, `FolderWorkoutEditorScreen` (`light`, `dark`, `font_scale 1.3`, rest-pause + dropset open).

**Findings:**
- **P0:** Bottom drawer handle (`initialChildSize: 0.05, minChildSize: 0.05`) sat inside the Android swipe-home gesture zone; swiping up exited to the launcher.
- **P1:** Rest-pause header (`Rest-pause (rest, then continue)`) wrapped onto 2 lines and crowded the `Rest (s)` floating label; at `font_scale 1.3` on `320×640`, `Rest (s)` truncated to `Rest (...` and `Weight` truncated to `Wei...`.
- **P1:** Active `Publish` button and carousel pill `1` used black text/icons on terracotta/crimson.
- **P1:** Editor AppBar subtitle (`Today · Dec 29 · Saved 2:35 PM`) truncated to `Saved...` on `320×640`.
- **P2:** Set `Reps` label overlapped the top edge of the filled box without an outline notch; `Add set` button had a harsh dark border; carousel pill buttons were `32 dp` tall instead of `48 dp`.
- **P2:** Bottom bar text (`3 exercises · 3 sets`) truncated to `3 exercises · 3 ...` at `font_scale 1.3`.
- **P2 (Existing):** `Recovery Predictor` modal retained a light background briefly when OS flipped to Dark mode while already open.

**Root-Cause Fixes Applied Before Iteration 4:**
- Raised drawer `initialChildSize`/`minChildSize` to `0.085` with `48 dp` minimum handle height.
- Deepened Quiet Luxury Light accent (`#B04334`) and Dark/System accent (`#C82D3B`) for crisp white AA+ text/icons on primary controls; darkened Light `subText` to `#4A6B4A`.
- Shortened rest-pause header to `Rest-pause · then continue` (`maxLines: 1`) with `6 dp` spacing above compact `Sec` / `lbs` / `Reps` inputs.
- Switched editor set inputs to `OutlineInputBorder` with `outlineVariant`, shortened `_saveStatus()` to `Saved` / `Editing` / `Saving…` / `Draft`, styled `Add set` with `outlineVariant`, shortened summary to `3 ex · 3 sets`, and expanded carousel pill tap targets to `48 dp` tall.
- Polished folder creation SnackBar copy (`Created folder "..."`), `Delete Folder?` `Cancel` color (`onSurfaceVariant`), and Steel draft detail line color (`onSurfaceVariant`).

## Iteration 4 — Post-Fix Visual & Upgrade Safety Verification

**Screens checked:** Reinstalled APK with `adb install -r` (preserving data & saved draft), `FolderWorkoutEditorScreen` (`light`, `dark`, `font_scale 1.3`, draft-restored banner).

**Verified:**
- **Pass:** App upgraded in-place cleanly with `Push Day` folder and autosaved draft intact (`Restored your saved draft · Start fresh`).
- **Pass:** Bottom drawer handle sits clearly above the Android gesture bar.
- **Pass:** Crisp white text/icons on `Publish` and active pill `1` in both Light and Dark themes.
- **Pass:** `Today · Dec 29 · Saved`, `Rest-pause · then continue`, `Sec`, `lbs`, `Reps`, and `3 ex · 3 sets` render with **zero collision and zero label truncation** at `font_scale 1.0` and `1.3` on `320×640`.

## Iteration 5 — End-to-End Publish & History Verification

**Screens checked:** `Publish` action returning to Workouts, updated `Weekly Breakdown` heatmaps, `All Workouts` history list, `Tuesday 12/29` Workout Details modal.

**Verified:**
- **Pass:** Tapping `Publish` saved all 3 exercises atomically to `Tuesday, Dec 29`, showed `Published 3 exercises to Dec 29.`, cleared the draft, and immediately updated the front & back muscle heatmaps.
- **Pass:** Workout Details displays `Bar Muscle-up` (`0 lbs x 10 reps`) followed by `↳ Set 1 follow-up:` and `Rest 15s, then 0 lbs x 10 reps` — **zero duplication of the main set line**.
- **Pass:** `logcat` (`AndroidRuntime:E`, `flutter:E`) completely clean across all 5 iterations.

## Rubric Assessment (Post-Fix)

### Nielsen's 10 Heuristics (0–4)
1. Visibility of System Status: **4/4** (`Saved`/`Saving…`, `Draft restored`, `3 ex · 3 sets`, `Published N exercises to Date`, heatmap update).
2. Match Between System and Real World: **4/4** (`Rest 15s, then ...`, `Rest-pause · then continue`, `Start fresh`, plain folder copy).
3. User Control and Freedom: **4/4** (Undo/Redo stack, `Start fresh`, Skip/Include exercise toggle, long-press delete confirmation, auto-saving Back).
4. Consistency and Standards: **3.5/4** (M3 components, matching muscle card badges, cohesive theme tokens; pre-existing modal theme capture edge case noted).
5. Error Prevention: **4/4** (Hidden long-press delete + confirmation, empty-folder SnackBar guard, publish disabled until valid sets exist).
6. Recognition Rather Than Recall: **3.5/4** (Latest entered lbs/reps defaults, carousel step pills, Steel guided draft example).
7. Flexibility and Efficiency of Use: **4/4** (Batch folder publishing, one-tap carousel jumping, Undo/Redo, autosave across interruptions).
8. Aesthetic and Minimalist Design: **4/4** (Quiet luxury surfaces, zero cluttered trash buttons, clean outlined inputs).
9. Help Users Recognize, Diagnose, and Recover from Errors: **4/4** (Actionable empty-folder and publish validation feedback, instant recovery via Undo/draft restore).
10. Help and Documentation: **3.5/4** (Contextual hints on empty folder and Steel draft chip; subtle Semantics hint on long-press delete).

### Cognitive Load Checklist
0/8 failures on the updated flows (single focus per carousel card, concise grouped controls, progressive disclosure for dropset/rest-pause/superset, smart latest-entered defaults).

### Persona Walkthrough
- **Alex (Power User):** Opens folder editor in one tap, flips cards with `1/2/3` pills or `Next`, logs all sets, hits `Publish` once.
- **Jordan (First-Timer):** Empty-folder guard teaches what to do; rest-pause wording reads like plain English; Steel's Log chip gives an exact copyable example.
- **Sam (Accessibility):** All new controls meet `48 dp` minimum touch targets, clear tooltips/semantics, AA+ white-on-crimson primary contrast, and clean `font_scale 1.3` layout.
- **Riley (Stress Tester):** Reinstalling mid-draft preserves edits; Undo/Redo covers structural + numeric edits; skipping exercises or entering 0-rep sets fails safely without corrupting history.
- **Casey (Mobile One-Handed):** Bottom drawer handle clears the gesture bar; `Publish` sits in the thumb zone; autosave survives app switches and calls.

## Emulator vs. Hardware Disclosure

- Verified live on `x86_64` Android emulator (`320×640`, `160 dpi`) using the non-ARM `needle_bridge_stub.cpp` build.
- **Requires physical ARM device / CI check:** On-device `libneedle.a` (`arm64-v8a` / `armeabi-v7a`) inference speed, real haptic motors, predictive Back animation smoothness, and `pytest -q evals` with Ragas (Python `pytest` was not installed in this local environment; `dart run tool/steel_policy_eval.dart` passed all 8/8 decisions locally).

## Focused Update — HybridLog 1.0.25 (Formatted Steel Responses)

**Screens checked on `emulator-5554` (`320×640`, Light, Dark, `font_scale 1.3`):**
- Weekly recap (`"Summarize my training this week."`) — verified structured metric tiles (`Workouts`, `Sets`, `Reps`, `Runs`, `Miles`).
- Last workout (`"What did I do last time"`) — verified one card per exercise with date badge (`2026-12-29`), dividers, `Set 1: ...` rows, indented `↳ Rest 15s, then ...` follow-ups, and wrapped `Sources` chip footer.
- Push workout plan (`"Plan a push workout"`) — verified `Suggested exercises` card with dividers and aligned muscle labels.
- Draft card & multi-line read split — verified numbered `Set N:` rows, `Draft` badge, and clean card separation.

**Findings fixed before release:**
- **P2:** Weekly recap repeated `"This week"` as both the bubble headline and card header; suppressed redundant card title when it matches the bubble headline without a badge.
- **P2:** Metric tiles used uneven `Wrap` widths; switched to equal-width 2-column tiles via `LayoutBuilder`.
- **Pass:** Zero `AndroidRuntime` or `flutter:E` errors; `39/39` Flutter tests passed, `0` analyzer issues, `8/8` Steel policy eval decisions matched.

## Focused Update — HybridLog 1.0.26 (Natural Date Parsing, Future-Date Filtering & Conversational Steel)

**Root causes fixed:**
- `NeedleWorkoutService.requestedDateIn` only matched `YYYY-MM-DD`, `today`/`yesterday`, and plain `Month D`, failing on `12/24/26`, `12/24/2026`, `12/24`, `dec 24th`, relative days (`3 days ago`), and weekdays (`last friday`). Added `requestedDateDetails` returning `{date, explicitYear}`.
- Queries without an explicit year (e.g. `dec 24th`) now match `(month, day)` across logged dates on or before today and pick the **most recent year** (`2026` over `2025`).
- Default queries (`this year`, `latest`, `longest`, `shortest`, `average`, etc.) now exclude future-dated entries (e.g. `2027-01-01`) unless the user explicitly asks for a future year or upcoming/scheduled items.
- Added full intent and period handling (`longest`/`shortest` run, `average`, `most logged`, `when did I last`, `last N days/weeks`, `this/last month`, `this/last year`, explicit year, month names, `all time`) plus multi-turn follow-up preservation (`what about 2025?`, `what about 2026?`, `how about the day before?`).
- Softened Steel's tone and layout: single-value and single-exercise answers render as direct natural prose instead of nested cards; heavy bordered `Sources` chips replaced with a subtle inline footer; multi-exercise workouts and lists remain cleanly separated.
- **Verified:** `40/40` Flutter unit/widget tests passed (covering every reported scenario), `0` analyzer issues, `8/8` Steel policy eval decisions matched.
