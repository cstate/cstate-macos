# cState for macOS

cState for the Mac is open source software under the [Mozilla Public License 2.0](LICENSE). If you pass on a changed version, you share the source of the files that you changed. You can combine them with your own code under another license. It is in beta.

## Download

Get the signed and notarized app from [GitHub releases](https://github.com/cstate/cstate-macos/releases/latest). It needs macOS 13 or later. A Mac App Store version with fewer features is coming soon.

## Build

This repository alone does not build the whole app. `Sources/CStateUI` and some other files are links into `../cstate-ios`, which is closed source. With both repositories side by side:

Install Xcode and XcodeGen, then run:

```sh
xcodegen generate --spec project.yml
./build.sh
```

The script builds an ad-hoc signed universal direct-download app. An ad-hoc copy cannot read the account token in the Keychain: it starts signed out and forgets its sign-in when it quits. The Xcode cState scheme builds the sandboxed Mac target.

Monitors on the Mac need the program that `../monitorbot/engine/build.sh mac` makes. `build.sh` puts it into the app and signs it. The Mac App Store version has no such program and hides these parts.

## Identity and pairing

- App bundle: `com.uncascade.cstate.macos` for the direct download. The Mac App Store build uses `com.uncascade.cstate.ios`, because App Store Connect has one app for iPhone, iPad and Mac.
- Shared CloudKit container: `iCloud.com.uncascade.cstate`.
- Shared app group: `group.com.uncascade.cstate`.
- Source signing team remains the original developer team; new Apple identifiers/profiles must be registered before device/distribution signing or real iCloud pairing.

The copied apps use separate identifiers from Sleep Switch. They do not migrate or read its private CloudKit database. Both cState platform forks must use the same new container and protocol models. Shared source files are copied directly for now; no additional shared-framework repository is required.

## Product boundaries

This repository contains the native Mac app and its existing helpers. The `cstate/cstate` repository remains the independent public/private page generator. MonitorBot is the optional server backend; this fork retains the existing private-iCloud transport and now includes a separate optional MonitorBot client.

See `PROVENANCE.json` for source revision and included working-tree file hashes. The notices of others are in `THIRD_PARTY_NOTICES.md`.

This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

## Monitoring in cState

cState is the Mac menu-bar app: one main window holds the Inbox, Monitoring, AI (agents, sessions, board, skills), Devices and This Mac, with storage, power and cooling inside This Mac. **Settings** in the sidebar holds every setting in tabs. The Floating Panel has its own window, and an open chat or form can move to one. An optional private iCloud link connects the iPhone app. MonitorBot remains the separate Node CLI/service for servers and monitoring jobs; connecting to it does not install or start a daemon inside cState.

Choose **Open cState…** in the menu bar or **Window → Open cState**. `--monitoring` opens that workspace after normal app startup; the older `--monitorbot` argument remains an alias. Public static pages need no API token. Scoped MonitorBot connections enable history, incident/record updates, paging and on-call controls. Their tokens use local, device-only Keychain; metadata stays in UserDefaults and is not copied to CloudKit.

The menu starts with attention from the selected connection and local network/thermal warnings. Its items open the relevant incident or workspace. **This Mac** groups awake, display, cooling and agent-finish controls; **Monitoring** opens monitors/components and incident updates; **My status** shows the linked member's current on-call shifts and opens schedules or cover requests. **AI** holds agent/session tools and companion result sharing. The full app and menu share one connection model. Missing, failed or stale observations remain unknown; an unlinked identity is never treated as off call. A local switch does not change a real on-call rotation.

**⌘,** opens the Settings page of the main window. **Appearance** starts with independent Dock and menu-bar visibility controls and persistent Standard/Larger/Largest text sizes; View offers Increase Text Size (**⌘+**), Decrease Text Size (**⌘−**) and Actual Text Size (**⌘0**). The same preference scales cState-authored monitoring, Operator, Insights and preferences text. iOS retains system Dynamic Type.

## Pricing

The Mac App Store version sells the Solo plan as a monthly subscription, the same one as on the iPhone and iPad (`Sources/CStateUI/CSSoloPlan.swift`). It pays for one workspace of your cState account. The version from our website sells nothing in the app: its **See the plans** button opens [cstate.app](https://cstate.app/pricing/), which has Solo, Pro and Enterprise. Reading public status pages stays free.

## Incidents

Incidents has All/Active/Resolved/Archived tabs and a search over titles and affected parts. Menus filter by type, severity and component, a Pinned chip shows only pinned entries, and the list sorts newest or oldest first. Rows keep the title, reported date and written state together, and a pin marks a pinned entry.

The incident editor supports affected-component selection, severity and state, summary, pinning and maintenance dates. Its Markdown toolbar formats the selected text and supports undo; Write/Preview keeps the draft intact. Updates append to the existing history, while metadata-only saves leave the public body unchanged. Cancel/Escape protects changed drafts; **⌘Return** submits a valid draft on Mac.

Dry runs keep the editor and its text open, with confirmation in the fixed action footer. Monitoring restores the last selected connection. Background refreshes retain write exclusion until the outstanding action completes.

## Security

Security shows what cState Monitor found when it scanned your code. It needs a cState Monitor connection with Security turned on. The sidebar row **Security** sits after On call. Without a connection the row is hidden. The pane tells you plainly when the server has Security off, when the token cannot read it, or when the server is too old to have it.

- **Findings** lists open findings in sections by severity. A row shows the severity, the title, `repository, file:line`, whether the code uses the package ("Used" or "Not used") and the age. Filter by repository, kind and state. **Hide not used** hides findings in code the project does not use and shows how many it hides. Search covers title, file and package. **J** and **K** move, **Return** opens, **D** dismisses and **S** snoozes.
- **Dependencies** lists package advisories in risk order, with the reachability, known-exploited and EPSS marks the server reports, then package updates.
- **Repositories** shows the branch, last scan, progress and month spend of each repository. **Scan now** starts a scan. **Scan at half price** shows only when AI is on and the provider offers batch. A batch scan waits at the provider. The pane shows "Waiting for Claude, hunting, 42 requests" and the time of the next check. You can also edit a repository, delete its checkout and add a repository.
- **Responses** lists what cState did, what runs and what needs you. A response shows its steps, the checks, the change and **Undo**.
- **Updates**, **Servers**, **Surface** and **Tests** show package updates, your servers, your hosts and suppliers on the internet, and security tests by an agent. These tabs need a newer MonitorBot.
- **Setup** also holds runners, rules, connections and how much cState may do by itself. It holds the AI providers (with the half-price batch switch), the budgets and the alert rules.

A finding opens in a sheet: what it is, where it is (the lines around it), the trace, why it is confirmed, whether the code uses it, and the suggested fix. **Write a change** asks the server's AI provider for a diff. That uses tokens, so it only runs when you ask. **Let cState fix it** starts a runner: it updates the package or lets an agent fix the code, runs your checks and opens a pull request. You can also send the finding to an agent on this Mac, copy it as a prompt, open it in the git host, dismiss it with a reason, snooze it or reopen it. A dismiss or snooze from the list has an Undo for eight seconds. **Open fix PR** shows only when the server reports a fix pull request.

**Send to agent** opens Codex or Claude Code in a Terminal window on this Mac, in the repository folder, with the prompt from the server already typed. The agent asks before it changes anything. cState passes no flag that skips those prompts. If no agent is installed, the sheet says so and offers **Copy as prompt**. The Mac App Store build cannot start other programs, so it offers **Copy as prompt** only.

Changing anything (add or edit a repository, start or stop a scan, dismiss, snooze, AI keys, budgets, alerts) needs a token with the `admin` right. Reading needs `security`. cState does not call a repository secure. An empty list reads "No open findings in the last scan".

The menu bar attention list shows "N critical or high findings" and opens Security. Overview and Inbox show the same count. Security data is read while the pane or the menu is in use: every 5 seconds during a scan, every 30 seconds while a scan waits at the provider, and every minute otherwise.

The server's list of Security alerts for Inbox is not available yet. The Inbox row comes from the finding counts. A tap on a Security push opens the finding or the response that it names.

## AI and Devices

The main sidebar includes **AI** and **Devices**, with **This Mac** beneath Devices. These local sections work without adding a status page or MonitorBot connection.

AI brings the existing local Agents, Sessions, Board, Skills and Automation tools into the main window. It uses the existing Codex/Hermes adapters and source permissions; it does not introduce a cloud AI service. A chat opens beside the board with its messages, a summary and a field to answer it. The direct-download version sends the answer through the `codex` or `claude` command on this Mac. The App Store version copies it and opens the chat. An iPhone sends its answers through the same commands (`CompanionOperatorRequestHandler`), except to a chat that the Claude app has open. Board grouping and all filters remain available through native menus. The Board also shows the sessions of the Claude desktop app, grouped by its own sidebar sections. Those cards are read-only: cState cannot move them between sections, and **Open in Claude** opens the session in the Claude app.

This Mac shows live CPU and memory usage, local disk capacity/available space, battery and power source, estimated power when reported, temperature, fan RPMs and available sensors. About this Mac includes macOS, processor count, thermal state and uptime. It reuses the Sleep Switch-derived readers; device values refresh every five seconds while the app is active, and **⌘R** refreshes the selected workspace.

Phosphor Regular icons identify the sidebar, workspace toolbar and device rows. CPU, memory and disk usage turn amber at 80% and red at 95%, with explicit warning text; battery warnings start at 20% and 10% remaining. Memory usage is the existing host estimate, not macOS memory pressure. The disk reading covers the volume containing the app's home directory and stays local. Missing readings remain unavailable. The icon license ships in `THIRD_PARTY_NOTICES.md`.

Cooling data depends on the direct build, its signed cooling helper and hardware support. The helper is sandboxed (`Config/FanHelper/CStateFanHelper.entitlements`): macOS remembers for each bundle ID that a sandboxed build ran, and then refuses an unsandboxed helper with "Operation not permitted". New file, IOKit or process access in the helper needs an entitlement. The App Store target says that it cannot control the fans; the helper-free preview shows unavailable readings explicitly; they do not fabricate RPMs, temperatures or power estimates.

This Mac has three pages: Storage, Power and Network. Power also shows the saved energy history, and AI shows the saved agent activity. A right click on the Network or Storage tile, or **Settings → Data**, turns that reading off. Storage measures the disk with `getattrlistbulk` (`StorageScanner`), finds what can go (`StorageAdvice`), and removes only what the person picked, after a last check (`StorageGuard`). Without Full Disk Access the scan leaves out the folders that macOS protects, the Trash included, so no permission dialog opens. The App Store version can measure a folder that the person picks and cannot delete.

The Network page lists the apps that use the network, the companies on the other side and the open ports. One `nettop` process counts the bytes while the page is open (`NetworkReader`), and `NetworkBook` keeps the last 15 minutes in memory. The direct version also loads the private `NetworkStatistics` framework, which sees connections shorter than three seconds. It uses `nettop` alone when the framework changes. The App Store version never loads it, so short connections show there as "Without detail". `Assets/address-owners.bin` gives the company of an address. `node build-address-owners.mjs` makes it again from the monthly DB-IP list.

Site names need a system extension (`Sources/CStateSiteNames`). `build.sh` adds it only when `CSTATE_SITE_NAMES_PROFILE` points to its provisioning profile. Both App IDs need Network Extensions, and the app also needs System Extension. Without them the choice does not show.

**Devices → Alerts → Send problems to Monitor** reports device problems to the selected MonitorBot server through `POST /v1/devices/alerts`. It is off by default. It needs a server that reports `deviceAlerts` in `GET /v1/status`, and a token with the agent role or above. It sends one alert when a problem starts and one when it ends: a phone with a low battery, a disk with less than 10% free, or a Mac that is too hot. A failed request is tried 3 times. The code is `MonitorBotDeviceAlerts`, which both apps share.

**AI → Usage** counts the use of Claude Code and Codex. `UsageReader` reads only the new part of each log, and `UsageStore` keeps one row for each hour, chat and model in `Usage.sqlite`. `QuotaReader` asks `claude -p "/usage"` and `codex app-server` for the limits. It never reads their sign-in. `UsageForecast`, `UsageAnalysis` and `UsagePlanner` are plain functions without views. Prices, plan prices and special periods are in `ModelPrices.swift`: change them there when a vendor does. The App Store version starts no commands, so it has no Claude limits.

`AgentWorkWatch` decides when an agent works and when all of them are done. Claude Code writes `busy` or `idle` for each open chat in `~/.claude/sessions`. A round ends after 60 quiet seconds. `AgentNotices` sends the messages to this Mac, the Inbox and the iPhone.

`AgentPreference` holds the order of the agents and the agent for each kind of work. Every place that starts an agent asks `CStateAgentLauncher.installed(for:)`.

## Local UI verification

The debug build takes `--cs-size 760x1300`, `--cs-storage`, `--cs-scan disk` (or the path of a folder), `--cs-storage-open <path>` and `--cs-settings`.


`Tests/MonitorBot/build-preview.sh` builds the actual app delegate, menu-bar menu, application menu, Settings and production workspace sources in a separate local test bundle. It starts at the 760 × 540 minimum window size. Its compile-only local-preview mode leaves iCloud, automatic power actions, login-item registration and cooling-helper startup inactive and separates preview history databases. Production targets retain their existing capabilities and signing requirements.

For incident interactions, set `CSTATE_INCIDENT_DEMO_FILE` to a disposable MonitorBot `demo.json`, then run `Tests/MonitorBot/build-incident-preview.sh`. It builds the same full app shell and adds an in-memory loopback fixture connection; it does not save fixture credentials to Keychain. Test actions write only to that disposable local backend. The fixture path accepts localhost/127.0.0.1 only and is compiled out of production targets.

The full signed application, iCloud pairing, helpers, push delivery and distribution still require valid Apple provisioning and separate validation. A local preview or SDK build does not prove those services work. Source/client tests are available in `Tests/MonitorBot/run.sh`; native results are recorded in [the suite recheck](../cstate/plans/010-v7-native-and-design-results.md) and [incident UI verification](../cstate/plans/012-v7-native-incidents.md).

For isolated mutation/connection/notification regressions, run `/bin/zsh Tests/MonitorBot/run-state-tests.sh`. It uses an injected in-process transport and a disposable preferences domain, with no Keychain or network calls. The normal Monitoring suite includes it.

For resource thresholds and the read-only volume sampler, run `/bin/zsh Tests/Devices/run.sh`. `/bin/zsh Tests/Devices/render.sh` produces offscreen images of the actual readout components in light, dark, larger text/narrow and unavailable states. It uses fixture readings in an isolated bundle and opens no application window; this is component rendering, not interactive full-app acceptance.

## App icon

`Assets/AppIcon.icon` is authored in Icon Composer from the canonical cState outline and dot, as two glass layers. Both are black on orange, and orange on black in the dark appearance; system Mono produces the clear/tinted variants. Both the direct build and Xcode target compile the layered package alongside legacy icon assets. The iOS project uses the same package at `Companion/AppIcon.icon`; keep the two equal. The alternative icons are in `cstate-ios/Companion/`. After a change there, run `../cstate-ios/render-icons.sh`, which also renders `Assets/DockIcons`. Composer previews and compiled Aqua/DarkAqua/tintable rendition metadata are local evidence; device/store appearance remains separate.
