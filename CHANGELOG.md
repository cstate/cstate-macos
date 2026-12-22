# Changelog

## Unreleased security responses — 2026-12-22

- The Security pane has new tabs: Responses, Updates, Servers, Surface, Tests and Setup. You can approve, deny, stop, retry or undo a response.
- **Let cState fix it** on a finding starts a runner. A code change comes as a pull request.
- Setup adds runners, rules and connections. Servers, Surface and Tests add a server, a domain, a supplier or a test. A token shows once.
- A `security.response` push opens its response.
- Verified: a debug build with preview data, and the new requests against a local MonitorBot. Not verified: `build.sh`, and the connection, domain and supplier forms by hand.

## Unreleased Dock icon — 2026-12-20

- New default app icon: a black mark on orange, the same as the iPhone app.
- Settings > Appearance > Dock icon offers Orange, Classic (the old icon), Black, White and Night.
- macOS has no alternate app icons, so cState draws the chosen icon while it runs. A Dock tile plug-in (`cStateDockTile.docktileplugin`) shows it while cState is quit. The app tells the plug-in each choice, and on each launch, through a distributed notification.
- A chosen icon other than Orange does not follow the dark or tinted Dock styles. Finder shows Orange for a quit cState.
- Verified: both builds pass, and a test harness loaded the plug-in, sent it a choice and got the drawn icon back. Not verified: the real Dock after a quit, the Settings pane, and Mac App Store review of the plug-in.

## Unreleased Security — 2026-12-15

- Added a **Security** pane that reads cState Monitor's `/v1/security` API: Findings, Dependencies, Repositories and Setup. The sidebar row shows only with a connected cState Monitor. The pane says plainly when Security is off on the server, when the token cannot read it or when the server is too old.
- Findings has severity sections, reachability chips (Used or Not used), filters, search, **Hide not used** with a count, and J, K, Return, D and S keys. Dismiss and snooze can be undone for eight seconds.
- A finding opens a sheet with the code excerpt, trace, why it is confirmed, reachability and the fix. **Write a change** asks the server's AI provider for a diff only when you ask. **Open fix PR** shows only when the server sends one.
- Repositories shows progress, month spend and scan history. Scans can run at half price when the AI provider offers batch. A waiting batch scan shows the step, the request count and the next check. Setup manages AI providers, budgets and alert rules.
- **Send to agent** opens Codex or Claude Code in Terminal with the server's prompt, without any flag that skips the agent's approval prompts. If no agent is installed, the sheet offers **Copy as prompt**. The Mac App Store build offers **Copy as prompt** only.
- The menu bar attention list, Overview and Inbox show open critical and high findings and open the pane.
- Added `Tests/MonitorBot/SecurityDecodeAcceptance.swift`. It checks the Security models against unknown fields and values, and the client against a stubbed server.

## Unreleased device icons and resource warnings — 2026-11-01

- Added Phosphor Regular icons to the sidebar, workspace toolbar and device readouts, retaining native selection, action targets and accessibility names.
- Added local disk capacity/available-space sampling. CPU, memory and disk usage show amber/text warnings at 80% and red/text warnings at 95%; battery warnings use 20% and 10% remaining.
- Readout bars, percentages and warning text adapt to light/dark appearance and app text size. Missing values remain unavailable. Added threshold/storage tests and offscreen production-component fixtures; interactive full-app validation remains separate.

## Unreleased workflow correctness — 2026-10-31

- Keep incident drafts open after dry runs and show feedback in the fixed action footer. Distinguish applied, dry-run and failed outcomes.
- Keep pending writes exclusive while background refreshes finish, persist the selected connection and consume initial notification routing once.
- Add in-process mutation/selection/routing regressions to the normal Monitoring test command; the new state suite needs no Keychain or network access.

## Unreleased cState native UI — 2026-10-31

- Standardized app action controls with one capsule/circle style, 44pt minimum targets, neutral glass secondary actions and ember primary actions. Monitoring, editors, Settings, local tools, Insights and companion windows share the policy; Back has a labelled 94×44pt minimum.
- Added native interactive Liquid Glass on macOS 26, with opaque capsules for older systems/Reduce Transparency/increased contrast and quieter press feedback for Reduce Motion. All Markdown commands fit alongside the relocated Write/Preview selector.

- Enabled sidebar labels and icons remain readable instead of looking disabled. Selection foregrounds follow native background prominence; native keyboard selection, app text scaling and one accessible name per row remain intact. Removed empty divider rows from the navigation sequence.

- Recover the sidebar after resizing/collapse from the toolbar or View menu (Ctrl-Cmd-S). Detail views have one labelled native Back button, Cmd-[ and local AppKit swipe tracking that respects scrolling and Reduce Motion.
- Replace the bare Saved message with outcome-specific, dismissible destination footers. Dry-run results remain explicit; maintenance/announcement and metadata-only edits receive accurate confirmations.

- Reorganized the menu bar around attention, This Mac, Network, My status and AI. Incident, monitor, on-call/cover, device and AI actions open the matching main workspace; inherited power/agent controls and platform safeguards remain available in their relevant groups.
- Shared selected-connection data between the menu and window; added honest stale/unknown/disconnected states, linked-member on-call status and attention-driven menu-bar indicators. Dock reopening and Window → Open cState now lead to the main app.

- Added incident search, state tabs, severity/type/component/pinned filters and date sorting, with readable title/date/state rows and reset/empty states.
- Expanded incident authoring with a live searchable component picker, state/severity, summary, pinning and maintenance dates; selected-text Markdown actions, undo and Write/Preview. Updates preserve history and metadata, including metadata-only saves.
- Improved native incident controls, text hierarchy, contrast, leading alignment, fixed composer actions and detail navigation. Verified the full Mac app in light/dark and Largest text; iOS has shared source and a successful simulator-SDK build, with rendered iOS verification still separate.

- Added AI and Devices to the main sidebar, including This Mac with live CPU/memory, battery/power and existing cooling-helper readings. Local tools work without a MonitorBot connection.
- Embedded existing agent, session, board, skill and automation tools; condensed board filters into a native menu and matched embedded automation to the flat workspace.

- Monitoring is a workspace in the full cState menu-bar app, alongside Operator, local AI sessions, machine tools and Insights. MonitorBot remains the external CLI/service; `--monitoring` and the legacy `--monitorbot` alias open this workspace after normal startup.
- Replaced oversized identity/dashboard slabs with the exact small wordmark, compact toolbar, ember selection, consistent baseline rows and readable light/dark semantic colors. Retained actions, static connections, forms and draft guards.
- Added persistent Standard/Larger/Largest app text sizes, View-menu text commands and focused-workspace Refresh/Cmd+R routing. Cmd+, opens the inherited Settings shell.
- Put independent Dock/menu-bar visibility controls at the top of Appearance. Added a layered Icon Composer asset for light, dark and system clear/tinted treatments, keeping legacy fallbacks.
- Actual Mac workspace/Settings interactions and Icon Composer previews supplement source/client tests. Full signed services, real iCloud/helpers/push, native distribution and iOS screen proof remain separate; see ../cstate/plans/010-v7-native-and-design-results.md.


## Unreleased MonitorBot design repairs — 2026-10-30

- Current detail screens display action failures; refresh retains last-known data and age, while a changed connection clears the prior destination.
- Monitor history reloads after successful actions. Incident details render headings, lists and inline Markdown; on-call ranges use localized dates with timezone context.
- Nonempty incident drafts require an explicit discard; empty editors still dismiss directly. Universal build and real HTTP model/client tests pass; native screen interaction remains unverified.


## Unreleased MonitorBot client — 2026-10-30

- Added Window → MonitorBot with separate Keychain-backed backend and credential-free public connections, typed monitor/incident/on-call actions and scoped controls.
- `--monitorbot` opens the independent client without starting CloudKit/hardware helpers. Existing session/helper workflows remain available.
- Universal app/helper build and compiled Swift-to-loopback acceptance pass. Native screen interaction, signing/notarization and distribution remain separate validation.
