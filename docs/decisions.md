# docs/decisions.md — Architecture Decision Log

Decisions are recorded here as they are made.
Format: **ADR-NNN: Title** | Date | Decision | Reason | Alternatives considered.

---

## ADR-001: Duplicate severity vs. overall colour — README §13 inconsistency

**Date:** 2026-11-24 (Resolved: 2026-12-10)
**Status:** DECIDED

**Decision:**
1. Duplicate active ingredients must **always** be detected and reported in `duplicates` as an **independent precaution** (`severity: "precaution"`), separate from DDI severity (`minor` / `moderate` / `major`).
2. Do **not** assign `Red` or `Yellow` clinical DDI severity solely because an ingredient is duplicated, and do **not** fabricate a clinical severity for duplication.
3. The `overall` colour (`green` / `yellow` / `red` / `grey`) is determined by verified DDI findings, confirmed allergy conflicts, and dataset coverage (`grey` when coverage is incomplete or unchecked). Duplication precautions are always displayed prominently alongside the overall status.

**Reason:** Preserves clinical honesty (avoids inventing clinical severity for duplicate salts) while ensuring patients and caregivers never miss duplicate-ingredient precautions.

---

## ADR-002: State management — Riverpod chosen

**Date:** 2026-11-24
**Status:** DECIDED

README §9 says "Riverpod (or Bloc) — pick one and stay consistent."
**Decision:** Riverpod.
**Reason:** Smaller boilerplate for a small screen count; provider overrides make testing clean.
No switching — all features in all phases use Riverpod.

---

## ADR-003: Navigation — Navigator.push with constructor arguments

**Date:** 2026-11-24
**Status:** DECIDED

**Decision:** Use `Navigator.push` with `MaterialPageRoute` and typed constructor arguments.
No go_router or named routes for Phase 3.
**Reason:** Avoids an extra dependency; type-safe; straightforward for ≤6 screens.
go_router can be adopted in Phase 5 if deep-linking or complex back-stack management is needed.

---

## ADR-004: Mock data scope

**Date:** 2026-11-24
**Status:** DECIDED

Per Phase 3 spec, mock data must NOT contain invented medical information.
Exact contents allowed:
- Crocin 500 and Dolo 650 (paracetamol) — from README §13 example.
- Sample Aspirin 75 mg and Sample Warfarin 5 mg — clearly labelled "sample".
- "Unknown Strip" — medicine with no known ingredient, to demonstrate grey state.
- One interaction: aspirin + warfarin, severity major, with placeholder description text
  (explicitly not a medical claim; source text to be provided by Person A).

No other brand names, salts, or interactions are present in the codebase.

---

## ADR-005: Confirm screen → "Yes, add it" navigation

**Date:** 2026-11-24 (Updated: 2026-12-10)
**Status:** DECIDED

After explicitly confirming a medicine, the app pops all intermediate screens (Scan, Candidates, Find)
and navigates to `PostConfirmScreen`, where the user explicitly chooses the next step:
`Add Another Medicine` (`MyMedicinesScreen`), `Scan Another Strip`, `Search Medicine Manually`,
or `Check Safety Now`. Neither the camera nor the safety check triggers automatically.

---

## ADR-006: "Call my doctor / family" button — Phase 3 behaviour

**Date:** 2026-11-24
**Status:** DECIDED

The spec says the button "may show a dialog saying calling is not set up yet."
In Phase 3 the button shows an `AlertDialog` with the text from `Strings.resultCallDialogBody`.
Real calling (via `url_launcher` with `tel:` URI) will be wired up in Phase 5 or 6
using the `caregiver_contact` / `doctor_contact` from local settings.

---

## ADR-007: Camera plugin — `camera: ^0.11.1` chosen (Phase 4B)

**Date:** 2026-11-24
**Status:** DECIDED

**Decision:** Use the official Flutter `camera: ^0.11.1` plugin (`camera_android_camerax` on Android) for live preview, torch control, and single-frame capture.
**Reason:** First-party maintenance, full compatibility with Flutter 3.50.1 / Dart 3.14.0, and direct `XFile` output for upcoming on-device ML Kit OCR.

---

## ADR-008: Android camera permissions and optional hardware feature (Phase 4B)

**Date:** 2026-11-24
**Status:** DECIDED

**Decision:** Declare `android.permission.CAMERA` in `AndroidManifest.xml`, and mark `android.hardware.camera` and `android.hardware.camera.autofocus` with `android:required="false"`.
**Reason:** Allows installation on tablets/emulators without physical camera hardware while still supporting camera scanning and graceful fallback to manual search (`FindMedicineScreen`).

---

## ADR-009: Disable Kotlin incremental compilation on Windows builds (Phase 4B)

**Date:** 2026-11-24
**Status:** DECIDED

**Decision:** Set `kotlin.incremental=false` in `app/android/gradle.properties`.
**Reason:** Workaround for a Windows file-locking failure in `:camera_android_camerax:compileDebugKotlin` (`Could not close incremental caches ... .tab` under `BuildToolsApiCompilationWork`). Keeps Gradle 9.5 / AGP 9.3.1 debug builds reliable.

---

## ADR-010: Replace `ScanPlaceholderScreen` with `CameraScanScreen` (Phase 4B.1)

**Date:** 2026-11-25
**Status:** DECIDED

**Decision:** Route both `HomeScreen` ("Scan medicine") and `MyMedicinesScreen` ("Scan another") to `CameraScanScreen`, and remove the obsolete `ScanPlaceholderScreen`.
**Reason:** Eliminates dead-end placeholder navigation while preserving manual search fallback ("Type the name instead") directly inside `CameraScanScreen`.

---

## ADR-011: Ingredient-level DDI coverage tracking (`ddi_covered_salts`)

**Date:** 2026-12-10
**Status:** DECIDED

**Decision:** Track demonstrably covered `salt_id`s in `ddi_covered_salts`. A missing row in `interactions` may only be treated as "no recorded interaction" when both canonical salts in the pair are present in `ddi_covered_salts` (or verified by a live external provider). Otherwise, the medicines are marked `unchecked` (`grey`).
**Reason:** A `dataset_versions` row or partial DDI import must never imply universal ingredient coverage or produce a false `green` result.

---

## ADR-012: Allergy conflict & unknown-allergen uncertainty handling

**Date:** 2026-12-10
**Status:** DECIDED

**Decision:** Compare declared allergies only via exact normalized matching and verified `salt_aliases` (no fuzzy matching). Confirmed matches produce `exact_match` (`red`). Unknown/unmapped allergens or medicines with missing salts produce `uncertain` (`yellow`) alongside an explicit non-exclusion precaution.
**Reason:** Unknown or unmapped allergy terms must never be silently treated as a confirmed absence of allergy.
