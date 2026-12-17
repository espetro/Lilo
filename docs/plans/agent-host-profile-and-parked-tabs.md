# Agent host: profile mapping, wipe timing, background-host bug, parked-tab UI

Four related changes to how the agent host works. All concern `Lilo/Agent/`, `lilo-ui` settings/sidebar, and the Settings bridge.

## T1. Settings: pick which profile the agent space uses

Today the agents' profile is an implicit ephemeral "Agents" profile, auto-created and stored under
`agentsProfileId` (`AgentProfiles.swift:7-20`). The user should choose it: Settings > Agents gains a
profile selector mapping the agent space to one profile; agents keep prompting to switch
(`switch_profile`, `AgentProfiles.swift:115`) unchanged.

- Settings bridge (`SettingsBridgeHandler.swift`) exposes the current agents profile and the
  selectable profiles (the user's own, plus the ephemeral one as default).
- `lilo-ui/src/components/settings`: new row in the Agents section; picker lists profiles,
  excludes private spaces' profiles only if such a rule is wanted (start simple: all profiles).
- Setting it writes `agentsProfileId` and updates `engineFactory.agentsProfileId`
  (`BrowserContext.swift:341`, `WKEngineFactory.swift:157`). Spaces follow, as today, via
  `agentsSpaceIds` keyed per profile (`AgentFolders.swift:35-41`).
- Existing behavior to preserve: `switch_profile` consent flow and per-client grants
  (`profileGrantsKey`), and `profileList`'s `ephemeral` flag, which should now report the
  selected profile when it is the throwaway one.

Decision recorded: the selector changes where agents work *by default*; per-session overrides via
`switch_profile` remain, each requiring user consent as today.

## T2. Throwaway profile: wipe on session end, never on window close or quit

The wipe (`wipeAgentsProfile`, `AgentProfiles.swift:25-37`) is data-only (WebKit data store +
history) and runs at (a) agent-host start (`AgentControl.swift:123`) and (b) when the last session
with folders in the agents profile ends (`AgentControl.swift:650`). Neither deletes the profile or
the Agents space on quit today, but two adjacent behaviors do lose state around window close:

- Folder cleanup (`cleanedAgentsSpaceIds`, `AgentFolders.swift:50-59`) and `dropFolders`
  (`AgentFolders.swift:137-150`) delete agent tabs when a session ends and no window shows the
  space, or at the next agent's first connect. Window/quit events must not trigger either.
- Audit every call site of `dropFolders`, `dropIsolatedSpace`, `deleteFolderWithTabs` and
  `wipeAgentsProfile`; the allowed triggers become: session end (`AgentControl.end`), explicit
  user action, explicit agent tool (`reset_profile`), and launch-start wipe. A window closing or
  `applicationShouldTerminate` must be none of them. Where quit currently races the wipe
  (`applicationShouldTerminate`, `AppDelegate.swift:299`), verify no wipe is scheduled on that
  path.

Acceptance: quitting with an idle background host leaves the agents profile data and its tabs'
durable state intact; the next wipe happens only at the triggers above.

## T3. Bug: closing the last window stops the background agent host

Expected (`windowShouldClose`, `MainWindowController.swift:814-826`): with `agentControlEnabled`
and `agentBackgroundHost` both `"true"`, the last window's close enters `Headless` and keeps
serving agents. Reported: everything stopped anyway.

Investigate first, then fix:

- Confirm which condition fails on the user's build: key names (`agentControlEnabled`,
  `Headless.keepRunningKey`), stored values (the toggle may write something other than
  `"true"`), or the window hiding path (`Headless.enter`) racing teardown.
- Check `applicationShouldTerminateAfterLastWindowClosed` (`AppDelegate.swift:182`) and the
  single-window guard (`context.windows.windows.count == 1`) for Little-window or panel edges.
- Add a regression test in `LiloTests` mirroring `HeadlessTests.swift` for the
  settings-enabled path, and an activity-log line when the host enters or leaves background mode
  so the next report is diagnosable.

## T4. Background agent tabs visible and closable in the sidebar

Parked engines of hidden agent spaces are invisible and hold their pages' memory. Expose them:

- Native: `publishActivity` (`AgentControl.swift:172-241`) already computes
  `hiddenAgentsSpaceIds`; extend the payload with the parked tabs (id, title, host, agent
  client name, folder) of agents spaces, isolated spaces included. No new polling: reuse the
  existing coalesced publish.
- UI: in the sidebar, render these as one distinct agent group pinned at the bottom of the tab
  area, above the downloads/space buttons (`BottomBar.svelte`), with its own style and copy
  ("Agent tabs, background"). Not part of any normal space's tab list; hidden spaces stay hidden
  from the space switcher as today.
- Closing one row calls back over the bridge to close that tab for real:
  `AgentControl.closeTab` / `discardParkedEngines` (`AgentFolders.swift:206-212`,
  `BrowserStateStore.swift:560`) — this drops the engine, reclaiming memory and CPU. A group
  "Close all" does the same for the set.
- New bridge event or extension of `agentActivity` + a settings/agent handler; follow the
  existing `tabProtocol.gen.ts` generation flow (`make bridge-gen`) if the protocol changes.

## Order and scope

T3 first (bug, small, diagnosable), then T2 (audit + guard), then T1 and T4 (surface changes,
independent). Every user-visible change gets a release note via `make change`; locale keys go in
all catalogs. Verification: `make validate-scope` per slice; Swift tests that focus windows stay
to CI (`make ci-swift`).

## T3 root cause, measured (2026-12-02)

The host did not stop on the window close; it stopped on a quit. The system log at 15:17:24 reads
`Quit requested by an Apple Event from an unknown process; agent tool computer ran 0 s before`: an
agent's `computer` tool sent Lilo a Quit AppleEvent while it worked. `windowShouldClose` is not on
that path; a Quit AppleEvent goes straight to `applicationShouldTerminate`
([AppDelegate.swift:299](../../Lilo/App/AppDelegate.swift)), which never reads
`agentControlEnabled` or `agentBackgroundHost`, so the host died with the app. The exit itself
tripped the known macOS 26 os_log post-fork crash (EXC_GUARD in IconServices via AppKit): noise on
top, not the cause.

The fix guards termination: with the background host on, a quit that is not the user's (Cmd-Q key
or a menu or Dock click) and not system-initiated (logout, restart, shutdown) cancels the
termination and conceals the windows instead. `QuitSource` already classifies quit sources, so
the user-versus-programmatic distinction reuses it.

## Upstream pull requests

Added to the [upstream series](upstream-series.md) as agent-host entries, each reviewable alone:

1. `agent-host-quit-guard`: fix(agents): a programmatic quit no longer stops the background agent
   host. The termination guard, its classification helper and the tests. T3. Not visible; no
   captures. Depends on none.
2. `agent-wipe-triggers`: fix(agents): a window close or quit never wipes the agents' profile. The
   trigger audit and its guard. T2. Not visible; no captures. Depends on none.
3. `agent-profile-setting`: feat(settings): choose the profile agents work in. The picker, the
   write-back and the copy. T1. Visible; captures wanted. Depends on none.
4. `agent-parked-tabs`: feat(agents): list background agent tabs in the sidebar. The payload, the
   group and the close action. T4. Visible; captures wanted. Depends on `agent-profile-setting`
   only where the locale catalogs meet; rebase whichever lands second.
5. `agent-host-plan`: docs(agents): the agent host plan with the measured root cause. This file.
   Depends on the four above, as it references their behavior.
