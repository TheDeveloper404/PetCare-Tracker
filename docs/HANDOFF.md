# Handoff — 2026-12-15 (Claude → next agent / Codex)

Read AGENTS.md first. Work on `main`; the user commits. Nothing below is committed yet.

## Done in this session (uncommitted)
- A1/A2 (ADR 007): schema V1 CloudKit-compatible; store + photos in App Group `group.ro.acl-smartsoftware.petcaretracker`.
- B1 (ADR 008, premium): reminder `extraTimes` (up to 4 times/day) + `endDay`; editor, row text, backup, notifications.
- B5 (ADR 008, premium): `PetCareWidgetExtension` (small/medium, Home Screen only). Shared code in `PetCareShared/`.
- Review fixes 1–9, 11–13 (CHANGELOG "Review fixes"), plus simulator-found fixes (medium layout, widget locale via
  `.environment(\.locale, …)`, widget accent colour, paywall intro text, duplicate Back button in the reminder editor,
  unit-test host no longer writes widget state — `AppServices.writesWidgetState`).
- `PetCareLocal.storekit` + shared scheme Run option: local StoreKit purchase on the simulator (Run only, not tests).
- App Store screenshots regenerated in `docs/store/screenshots/` (1320×2868). Demo seed has a treatment course.

## Verification state
- Unit 54/54 after the last logic change. Last full `bash scripts/verify.sh`: see "Result" below.
- Known flake: twice a UI test runner was killed (SIGTERM) after all assertions passed; reruns of the same tests 6/6
  green. Likely Xcode/simulator contention (Xcode open on the same simulator). Not a code failure.
- Unit tests read the host app's `appLanguage`; if the simulator app was set to Română by hand, English assertions fail.
  Reset it in the app (Settings › Language › System) before running tests.

## Result of the last verify.sh
2026-12-15 16:39, final state: exit 0 — unit 54/54, UI 12/12 (screenshot test skipped as designed), Release build and static analysis passed. No open defects from verification.

## Completed after handoff
1. Captured the medium Home Screen widget in Romanian on iPhone 18 Pro Max at 1320 × 2868.
   The installed widget read the sample data from the App Group store. The PNG is `docs/store/screenshots/ro/6-widget.png`.
2. The widget gallery placeholder now has three sample care items localized in English and Romanian.

## Left to do
3. Backlog (decided, not bugs): #4 "Mark as done" semantics are now "shown dose; earlier days skipped"; #10 free import of
   course fields intentionally not stripped (data-preserving, ADR 004/006); #12 is fixed.
4. Before TestFlight: select the team for BOTH targets; App Groups must show the group on both (docs/DEPLOY.md, BACKLOG.md).
   Delete development installs once (schema and store location changed).
