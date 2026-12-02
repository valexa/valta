---
description: Forcing team members onto a new app version (manager app is exempt)
---

# Required Updates

The team member app (`valta`) locks itself behind an "Update Required" screen when the
appcast marks the newest release as critical for its build. The manager app is never
locked: it has no Sparkle feed and is not wrapped in `RequiredUpdateGate`.

## How to require an update

In `appcast.xml` (https://vladalexa.com/apps/universal/valta/appcast.xml), add to the
**newest** `<item>`:

```xml
<sparkle:criticalUpdate sparkle:version="16"></sparkle:criticalUpdate>
```

Every build **below** `16` is now locked until updated. Keep the element, with the same
or a higher minimum, on later items. Sparkle only evaluates the newest item, so dropping
it from a newer release would unlock older builds again.

Without the `sparkle:version` attribute, every older build is locked.

## How it works

- `SparkleUpdateManager.startRequiredUpdateMonitoring()` (called by `RequiredUpdateGate`
  in `valtaApp`) silently probes the appcast on launch and every hour
  (`checkForUpdateInformation`, no UI). Sparkle's own scheduled checks feed the same
  delegate.
- `didFindValidUpdate` with `item.isCriticalUpdate` locks the app. Sparkle resolves this
  against the running build. No update, or a non-critical one, unlocks it.
- The requirement is stored in UserDefaults, so offline launches stay locked until the
  installed build reaches the required one.
- While locked, `ContentView` is not shown, so nothing syncs. Pending changes stay in the
  on-disk queue and are saved after the update.

## Limits

- Builds before 1.5 (15) do not contain the gate. They still get Sparkle's critical-update
  prompt (no "Skip"), but can dismiss it. Once `storage.rules` is deployed, their saves are
  refused anyway (no `baseGeneration`).
- If the appcast cannot be reached, a build that has never seen the requirement stays usable
  (fails open).

## Unlock a machine for testing

```
defaults delete com.valexa.valta com.valta.requiredUpdate.build
defaults delete com.valexa.valta com.valta.requiredUpdate.displayVersion
```
