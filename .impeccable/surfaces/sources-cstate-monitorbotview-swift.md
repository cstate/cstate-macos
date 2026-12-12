---
version: 1
slug: "sources-cstate-monitorbotview-swift"
primary_target: "Sources/CState/MonitorBotView.swift"
related_targets: ["Sources/CState/CStateLocalWorkspace.swift", "Sources/CState/OperatorWindowController.swift", "Sources/CState/PreferencesWindowController.swift", "Sources/CState/ApplicationMenu.swift", "Sources/CState/main.swift"]
---

## Direction contract

THESIS: A compact Mac operator utility. Navigation, current work and supporting information have distinct roles.

OWN-WORLD: Exact cState wordmark at 96pt; paper/ink surfaces, ember native accent, semantic red/green, SF typography. No platform subtitle.

STORY: Choose a connection, address incidents/pages, inspect monitors, and see on-call context.

FIRST VIEWPORT: A 192pt sidebar beside flat aligned rows. Needs attention leads. Workspace title, small refresh and labeled incident action occupy the compact native toolbar. No duplicate body heading or dashboard slabs.

FORM: Native split workspace; existing-brand refinement; seed n/a. Operators use desks in varied light, so preserve native light/dark appearances.

INTERACTION: Native sidebar selection and pushes, compact controls, accessible focus, standard sheets and draft protection. Verify light, dark, 760pt minimum, detail navigation and long names. Preserve static mode and every existing action.


## Confirmed follow-up

The native product is cState, retaining the Sleep Switch-derived menu-bar/Operator/machine/agent shell. MonitorBot is an optional external CLI/service. Monitoring is one client workspace. Preserve the existing shell and do not present an isolated workspace as full-app proof.

Text size has Standard/Larger/Largest choices in Settings (Cmd+,) and View commands. Secondary text uses explicit light/dark contrast colors. Shared first-baseline rows, 20pt icon columns, 10pt gaps and 2pt row insets align text at 32pt. Content headings start at the toolbar title rail (12pt inset).


FINAL FOLLOW-UP: Appearance begins with independent Dock/menu-bar visibility switches, then app text size. The native .icon package compiles into both projects and the direct Mac bundle names the adaptive asset explicitly. The finish review scored focused Cmd+R resolved; no visual regressions were found in the supplied native/Composer captures. Keep device/service/distribution and resizing/status-popup proof exclusions.


## AI and Devices expansion — 2026-10-31

THESIS: Local tools belong in the same cState window as status-page work.

OWN-WORLD: Preserve the compact native sidebar, exact 96pt wordmark, warm paper/ink and ember selection. Flat local rows share existing type and contrast assets.

STORY: Open AI for existing agent/session/board/skill/automation tools; open Devices → This Mac for actual local activity, power and cooling readings. Neither requires MonitorBot.

FIRST VIEWPORT: AI and Devices follow the status-page destinations, with This Mac indented beneath Devices. AI uses native segmented selection. This Mac groups CPU/memory, power and cooling; About stays disclosed.

FORM: Existing-world expansion, no replacement identity or generated comp. Mac only; preserve shared iOS client behavior.

INTERACTION: Devices opens This Mac in the sidebar. Device readings refresh while active and Cmd+R targets the selected local workspace. Missing hardware readings remain unavailable; helper startup and source permissions retain existing behavior.

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance

## Incident composer expansion — 2026-10-31

THESIS: Compose a clear public incident without leaving the native workspace.
OWN-WORLD: Preserve cState's compact native forms, semantic colors, ember actions and adjustable text. Use familiar editor controls, not dashboard cards.
STORY: Choose affected components and impact, write formatted Markdown, preview, then publish. Existing incidents retain their history and metadata when updated.
FIRST VIEWPORT: Title and incident controls lead; components are selected from a searchable catalogue. The message editor has concise formatting actions and Write/Preview. Optional summary, pinning and dates stay under More options.
FORM: Existing-world expansion, no replacement identity or comp. Shared Mac/iOS implementation; Mac visual proof and iOS build proof stay distinct.
INTERACTION: Selected-text formatting and undo, component toggles, field validation, contextual maintenance dates, busy/error states and draft-discard protection. Preserve API revisions/idempotency and static-mode isolation.
FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance

FOLLOW-UP: Review the actual full cState workspace, not the former minimal incident test parent. Incidents have search, state tabs, severity/component/type/pinned filters and date sorting, readable name/date/state rows, and clear empty/reset states. Composer fields share a leading rail; native controls and actions have larger targets. Formatting controls use 32pt Mac / 44pt iOS targets. Mac footer stays fixed; scrollable options remain reachable at Largest text. The live catalogue model updates an already-open picker. Preserve the sidebar, AI/Devices, static isolation and existing draft/version protections.


## Native navigation recovery — 2026-10-31

THESIS: Resizing or navigating never strands the operator.
OWN-WORLD: Preserve the compact cState workspace, exact wordmark, SF typography, ember actions and semantic native appearances.
STORY: Reopen the sidebar, inspect a monitor or incident, act, receive a contextual confirmation and return to the same list/filter.
FIRST VIEWPORT: Sidebar recovery stays in the toolbar even when the column is collapsed. Detail navigation has one labelled native Back control, separate from sidebar recovery. Confirmations occupy a quiet dismissible footer in the active destination.
FORM: Existing-brand native Mac refinement; no replacement identity or comp; seed n/a. Shared feedback is mirrored to iOS, with SDK build proof rather than rendered iOS proof.
INTERACTION: Native splitter and column-visibility binding; View-menu/Ctrl-Cmd-S recovery; Cmd-[ and a bordered Back button; local AppKit trackpad swipe tracking with cancellation and Reduce Motion. Respect horizontal editors, other windows and sheets. Successful actions name the outcome; dry runs never claim publication. Actual hardware trackpad tracking remains unverified by automation.
FINISH: Required captures are navigation-expanded-light/dark.png, navigation-collapsed-light/dark.png, navigation-detail-light/dark.png, navigation-feedback-light/dark.png and navigation-largest-light.png under .impeccable/review. Review the four user-supplied screenshots as primary evidence.


## Sidebar accessibility — 2026-10-31

THESIS: Every enabled destination remains readable when unselected or the window loses emphasis.
OWN-WORLD: Preserve the compact native cState rail, SF typography and ember selection. Use semantic monochrome icons and opaque system label color for ordinary rows.
STORY: Identify a destination, move with keyboard arrows, and read the selected state without relying solely on color.
FIRST VIEWPORT: Eight named rows, no blank divider stops; This Mac remains indented. Selection carries native fill/semantics and a semibold title. Text and symbols share the native background-prominence-aware foreground.
FORM: Existing-world Mac refinement; no comp or new identity, seed n/a. Shared Mac-only code remains mirrored in iOS; iOS source is unchanged in behavior.
INTERACTION: Keep native List keyboard selection, app text-size scaling and full-row targets. Use opaque semantic label color on standard backgrounds and native primary on emphasized backgrounds; macOS 13 retains a gated native fallback. Decorative symbols are hidden from accessibility and each row has one name. Increased-contrast and non-key-window previews are test-only and do not change global macOS settings.
FINISH: Required native captures in .impeccable/review are sidebar-light.png, sidebar-dark.png, sidebar-largest-light.png, sidebar-contrast-light.png, sidebar-contrast-dark.png and sidebar-nonkey-light.png. The new user-supplied light sidebar crop is primary evidence. Do not treat earlier navigation reviews as proof of this repair.


## Rounded controls and Liquid Glass — 2026-10-31

THESIS: Action buttons share a coherent shape, target and response across cState.
OWN-WORLD: Preserve cState's exact branding, SF typography and ember primary actions; use native Liquid Glass for the control layer on macOS 26.
STORY: Navigate Back, operate a monitor, write an update, and use Settings or local tools with consistent actions.
FIRST VIEWPORT: Back is labelled and has at least a 94×44pt target. Icon actions are circles; text actions are capsules. Secondary actions are neutral glass and primary actions ember. Native content stays readable beneath the control layer.
FORM: Existing-world native Mac component refinement; user explicitly requested Liquid Glass and fully rounded buttons. No new identity or comp, seed n/a. Keep native list/card navigation, pickers, switches and tabs in their existing semantic roles.
INTERACTION: All app-owned action buttons share CStateActionButtonStyle via explicit style or the six hosting boundaries. Preserve actions, keyboard shortcuts, roles, draft guards and model permissions. Standard targets are at least 44pt; hover/press use native interactive glass and pressed-state feedback. Reduce Motion suppresses authored scale; Reduce Transparency/increased contrast use opaque capsules with stronger outlines. macOS 13 retains an opaque shape fallback.
FINISH: Required captures are glass-monitor-light.png, glass-monitor-dark.png, glass-incident-light.png, glass-incident-dark.png, glass-composer-light.png, glass-settings-light.png, glass-settings-dark.png, glass-ai-light.png, glass-largest-dark.png and glass-opaque-fallback.png under .impeccable/review. The two new user captures are primary evidence. Fallback capture is a preview-forced component path, not a live OS preference toggle.
