---
name: cState for macOS
description: A compact native workspace for monitoring, local AI tools and device activity.
colors:
  ember: "#BB3E16"
  action-dark: "#FFAA86"
  core-orange: "#F36B32"
  paper: "#FFFDF9"
  ink: "#171918"
  white: "#FFFFFF"
  secondary-light: "#575B58"
  secondary-dark: "#BEC4BE"
  healthy-light: "#216B40"
  healthy-dark: "#8BE0A8"
  failure-light: "#B52235"
  failure-dark: "#FF9AA6"
  caution-light: "#805000"
  caution-dark: "#FFD18A"
typography:
  title:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "21pt"
    fontWeight: 600
  subtitle:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "17pt"
    fontWeight: 600
  body:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "13pt"
    fontWeight: 400
  row-title:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "13pt"
    fontWeight: 500
  action:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "13pt"
    fontWeight: 600
  section:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "12pt"
    fontWeight: 600
  supporting:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "12pt"
    fontWeight: 400
  caption:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "11pt"
    fontWeight: 400
  badge:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "11pt"
    fontWeight: 500
  small-label:
    fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif"
    fontSize: "10pt"
    fontWeight: 400
rounded:
  status: "4pt"
  control: "8pt"
spacing:
  row-inset: "2pt"
  tight: "4pt"
  badge: "6pt"
  control: "8pt"
  row-gap: "10pt"
  content-rail: "12pt"
  action: "16pt"
  content-block: "20pt"
  section-stack: "22pt"
  text-rail: "32pt"
components:
  button-primary:
    backgroundColor: "{colors.ember}"
    textColor: "{colors.white}"
    typography: "{typography.action}"
    padding: "0 16pt"
  button-secondary:
    typography: "{typography.row-title}"
    padding: "0 16pt"
  button-icon:
    size: "44pt"
  status-badge:
    typography: "{typography.badge}"
    rounded: "{rounded.status}"
    padding: "3pt 6pt"
  workspace-row:
    typography: "{typography.row-title}"
    rounded: "{rounded.control}"
    padding: "7pt 2pt"
  icon-choice:
    padding: "0 16pt"
  sidebar:
    width: "192pt"
  wordmark:
    width: "96pt"
    height: "25pt"
---

# Design System: cState for macOS

## Device icons and capacity states — 2026-11-01

App-owned sidebar, toolbar and Devices readouts use the official Phosphor Regular SVG subset as template-rendered vector asset images. Content/navigation icons use 20pt; compact warning and directional icons use 16pt. Native window chrome, system controls and gesture affordances retain platform conventions. Decorative icons stay hidden from accessibility; labels and selection semantics remain native. The MIT notice ships with the application.

Device values live in flat, aligned rows. Percentage meters carry the same semantic color as their value and warning: green below 80% used, amber from 80%, red from 95%. Battery reverses direction, warning at 20% and critical at 10% remaining; its glyph reflects charge level/charging. Warning words and a warning-circle glyph accompany color. Memory labels describe usage, not system memory pressure. Nil or invalid readings show unavailable with no filled meter.

CPU, memory, battery and local disk rows use the existing app text-size preference. A separate metadata line carries memory byte counts or available/total disk capacity, aligned to the text rail. Volume names and metadata wrap. Readout accessibility values include the percentage, used/remaining direction, warning and relevant capacity detail. Storage is sampled locally from Foundation volume resource values; it is not published through the companion or MonitorBot.

## Overview

**Creative North Star: "The Compact Mac Operator Utility"**

cState is a native Mac utility. Monitoring, local AI tools and device activity share a quiet sidebar, a compact toolbar and aligned operational rows. The exact cState identity, warm paper, dark ink and ember actions give the utility a recognizable home without competing with incidents or live state.

The system follows Mac conventions for window chrome, navigation, menus, focus, sheets and forms. Density comes from shared alignment and concise labels. Light and dark appearances are both first-class; readable supporting information and the user's chosen text size are part of the layout.

This extraction covers Monitoring, Appearance preferences, the adaptive app icon, the reviewed Mac AI/Devices integration, the incident list, composer and detail expansion, the attention-first menu bar, native navigation recovery, readable sidebar states and shared rounded actions with native Liquid Glass. The menu brings the selected connection, local Mac state and personal on-call responsibilities into the same native utility. The local-tools extension includes the AI segmented navigation, Agents rows, embedded Automation sections, Board filter menu and Devices → This Mac presentation. The incident extension keeps search, filters, Markdown composition and public updates in that same native shell. Sidebar recovery, labelled detail navigation and contextual action confirmations keep the current work reachable. Existing Sessions, Board and Skills tools are embedded in the shared window; this record does not certify every detail, overlay or remaining Settings surface. MonitorBot remains an optional external CLI/service. Local AI and Devices work without a status-page connection.

**Key Characteristics:**
- Native split workspace with a compact unified toolbar.
- Local AI and device destinations alongside status-page work.
- Flat operational rows and shared text rails.
- Exact cState artwork with restrained ember actions.
- Explicit semantic colors for both appearances.
- Persistent text-size choices with wrapping names.
- Native incident composition with a fixed action footer.
- Attention-first native menus with direct destinations and explicit uncertainty.
- Persistent sidebar recovery, labelled Back controls and contextual action confirmations.
- Enabled sidebar labels and symbols retain contrast with native selection semantics.
- Label-contained action targets, capsule text actions and circular icon actions.
- Native interactive glass for controls, with opaque accessibility and older-system fallbacks.

## Colors

The palette pairs warm neutrals with ember actions and clear operational signals. Frontmatter values are extracted sRGB colors; native asset names remain the runtime authority. The sidecar tonal strips are generated previews, not additional native asset values.

### Primary
- **Ember** (`ember`): `CStateAccent`, the light `CStateAction`, the selected native navigation accent and filled primary actions. Filled actions retain white labels in either appearance.
- **Warm Peach** (`action-dark`): the dark `CStateAction` for links and native tints where a lighter action color is needed. Selected icon-choice capsules keep the primary action’s ember backing and white label in either appearance.
- **Core Orange** (`core-orange`): the established identity's orange core. It belongs to the artwork, rather than an additional interface accent.

### Secondary
These colors communicate state, rather than decorative emphasis. Each has a light/dark asset pair.
- **Healthy Green** (`healthy-light`, `healthy-dark`): `CStateGreen`; healthy, operational, resolved, accepted and completed states.
- **Failure Red** (`failure-light`, `failure-dark`): `CStateRed`; down, failed and triggered states.
- **Caution Amber** (`caution-light`, `caution-dark`): `CStateAmber`; disrupted and acknowledged states.
- Notices, active requests and requested cover use the appearance-aware action color. Unknown states use the supporting-text color.

### Neutral
- **Warm Paper** (`paper`): the light shared workspace content plane.
- **Deep Ink** (`ink`): the dark shared workspace content plane.
- **Supporting Ink** (`secondary-light`) and **Supporting Mist** (`secondary-dark`): `CStateSecondary`; metadata, section labels, column labels and supporting symbols outside the sidebar. These are explicit colors rather than reduced-opacity primary text.
- **White** (`white`): filled primary-action labels. Other main text follows native `Color.primary`, so it adapts with the system appearance.
- Sidebar row text and monochrome symbols use opaque semantic `NSColor.labelColor` on standard backgrounds. On macOS 14 and newer, `backgroundProminence` supplies native primary styling on emphasized backgrounds. Selection alone does not assign white content. These foregrounds are semantic system values, not additional sampled palette tokens.
- Sidebar, grouped forms, separators and standard control backgrounds use native materials and semantic colors; do not replace them with inferred screenshot samples.
- Menu selection, disabled notes and menu materials remain AppKit-owned. The optional menu-bar dot uses native system red for attention, yellow for uncertainty and orange for on-call; it does not introduce new brand palette tokens.

**The State Has a Name Rule.** Status color accompanies a written state and a small dot. Color alone never carries operational meaning.

**The Two Appearances Rule.** Resolve supporting text, action tints and status colors through their semantic assets in both appearances. Do not reuse a light-only value for dark supporting text.

## Typography

**Body and interface font:** Apple's system font, resolved by SwiftUI. The frontmatter uses a portable system stack; it does not request a bundled font.

**Character:** Compact, direct and familiar to Mac operators. Medium row titles establish the work; smaller supporting information keeps comparisons readable. The logo is vector artwork, never typeset text.

### Hierarchy
- **Title / Subtitle:** Markdown headings use the `title2` / `title3` roles in the frontmatter. Native window and navigation titles retain system sizing.
- **Body / Row title:** regular interface copy and medium operational names share the body size. Main action labels use semibold.
- **Section / Supporting:** semibold section names and regular supporting copy share a smaller step.
- **Caption / Badge:** timestamps, latency, columns, shift times and status labels share the caption step; badges use medium weight.
- **Small label:** compact chevrons and icon-choice names use the smallest step.
- Time and latency use monospaced digits, preserving the system typeface.

**The Shared Size Rule.** `cStateFont` reads `interfaceTextSize` through `@AppStorage`. Standard adds no points; Larger adds two; Largest adds four. These increments apply to the supported interface roles, including sidebar labels, local device values, Agents rows, embedded Automation text and incident names, metadata and composer labels. The Mac Markdown text view uses the same body-size increment. Automation applies the body role to its parent content and explicitly to action labels. Preserve wrapping and first-baseline alignment at every choice. Native menu items, toolbar titles and picker/segmented labels retain platform control sizing; the refresh and Markdown symbols have explicit fixed sizes. A larger native control size does not make every system-owned label follow `cStateFont`.

## Layout

The shared Mac workspace uses `NavigationSplitView`. The sidebar's preferred width is the frontmatter value, with native resizing constrained from (180pt) to (240pt). The normal window opens at (1180 × 740pt); the minimum content/window constraint is (760 × 540pt). These are native window constraints, not web breakpoints, and minimum-size captures do not establish interactive resizing behavior.

This Mac, Overview, Power, AI Automation and the page of an iPhone or iPad use `CSMacColumns`: one column, two from (1040pt) of content width, three from (1580pt). One column fills the width, and columns have a (40pt) gap. Lists (`CSMacRows`, `CSMacTableHead`) use the same steps: their rows run from left to right, then down. A page with lists sets `maxWidth: CSMacColumns.maxPage`. A page for reading keeps one (764pt) column in the middle of the pane.

The content plane is leading-aligned, capped at (900pt), with the content rail horizontally and the content-block space vertically. Repeated sections use the section-stack interval. The unified toolbar makes room for the shared action targets and supplies the current workspace title and actions; the body does not repeat that title.

**The Shared Rail Rule.** Row names, column labels and inset dividers share the text rail: row inset (2pt) + symbol column (20pt) + row gap (10pt). Section headings begin on the content rail, aligned with the toolbar's title rail. Use first-text-baseline alignment for mixed-size operational rows.

Monitor comparison columns reserve (70pt) for Checked, (70pt) for Latency and (110pt) for Status, all trailing-aligned. The name column takes the remaining space and can wrap. Standard flat Mac rows have a minimum height of (36pt), with vertical padding (7pt); they grow with wrapped text and text-size choices. Incident-list content has its own (44pt) minimum inside that shared row style, producing approximately (58pt) rows before a divider at Standard. Its symbol, title/date stack and trailing badge use center alignment, while the name and divider retain the shared text rail. Shift metadata remains beneath its name inside the shared text column.

Local Agents, Devices and This Mac reuse the content rail, content-block inset and section-stack rhythm. AI places a small native segmented picker above its content, without a second sidebar. Embedded Automation uses the same flat section grammar. This Mac groups Activity, Power and Cooling vertically; Sensors appears only when readings exist, and About this Mac remains a disclosure. Device metrics align compact linear indicators and trailing values; supporting value rows use first-text-baseline alignment. Keep these readings as rows, rather than a grid of dashboard tiles.

The incident list places search and Filters on one rail, followed by native state segments, result count and flat rows. The composer uses a (640 × 620pt) Mac sheet. Its form scrolls independently above a fixed footer, keeping Cancel and Publish reachable as text or optional fields grow. The form shares a leading field rail; Type and State sit together when they fit and stack when needed. Severity follows the Type rail and falls back from native segments to a menu when the row no longer fits. Use (20pt) form padding and section spacing, without promoting this sheet width to every editor.

The menu bar uses a compact native `NSMenu`, with separators and submenus carrying hierarchy rather than custom panels or descriptive rows. AppKit owns item spacing, selection, submenu placement, keyboard navigation and focus. Keep its geometry independent from the SwiftUI content rails and text-size tokens.

Appearance uses a native grouped form within a tabbed Settings window. Its opening size is (640 × 630pt), with a (560 × 530pt) minimum. Dock and Menu bar are independent controls at the top, followed by Text, Menu bar icon choices and Status dots. The icon gallery uses six flexible columns with the control gap. The form scrolls when its content exceeds the available window.

## Elevation & Depth

Operational content is flat. Sections gain structure from whitespace, shared rails and native separators rather than elevated cards. Standard window chrome, sidebar materials, grouped forms, menus and sheets keep their native depth. On macOS 26, app-owned actions use real SwiftUI regular interactive Liquid Glass; primary actions add the established ember backing and tint, while secondary actions use neutral glass. Toolbar items hide their shared background so they do not stack it behind the individual glass controls. Related actions use `CStateActionGroup` and `GlassEffectContainer` with the shared control spacing (8pt). Native material rendering owns the reflection and depth; no authored blur, shadow or sampled glass color is a token.

**The Flat Work Rule.** Keep Monitoring lists, local Agents rows, embedded Automation sections and device readings on their content plane. Reserve native grouped containers for forms and use local tonal feedback for pressed rows. Glass belongs to the control layer; selected icon choices use the shared prominent action treatment. This rule does not replace the inherited Board's task-card composition.

The app icon is a distinct identity material: Icon Composer owns its lighting, glass, background and appearance generation. Its group has a neutral shadow with opacity (0.5) and translucency enabled at (0.3). These are icon-assembly settings, not an interface shadow vocabulary.

## Shapes

Status labels use the small status radius. The control radius (8pt) remains the pressed-row geometry; it does not define action-button corners. Text actions and Appearance icon choices use `Capsule`. Icon-only actions use the same capsule shape in a square target, producing a circle. Native list/card navigation, tabs, segmented pickers, switches, text fields and content containers retain their existing system or content geometry.

The app icon preserves two exact layers from `Assets/AppIcon.icon/Assets/`: `Shell.svg` and `Dot.svg`. Both use a (1024 × 1024) canvas and the shared transform `translate(221.5 26.5) scale(3.4)`. The shell's canonical path remains unchanged; the core is the existing ellipse centered at (95, 143), with radii (35, 39). Do not redraw the mark as a letter, alter its proportions or fuse the layers into a painted icon.

`Assets/AppIcon.icon/icon.json` supplies the orange background with both layers in black. In the dark appearance the background is ink and both layers are orange. Default, Dark and Mono/clear appearances come from the layered Icon Composer asset. A clear appearance's visible wallpaper and lighting are system rendering, not new brand gradients.

**The Compiled Identity Rule.** Preserve the layered Icon Composer asset in the compiled app and name it through `CFBundleIconName = AppIcon`. A raster fallback does not carry the adaptive identity by itself.

The Mac direct and preview build scripts compile `Assets/AppIcon.icon` alongside the asset catalog with `actool --app-icon AppIcon`. `project.yml` and the generated Mac Xcode target include the same layered asset in Resources. Both `Info.plist` and `AppStore/Info.plist` explicitly name the compiled icon; the direct-build plist also retains the legacy `CFBundleIconFile` fallback. This records Mac asset wiring, without establishing iOS or distribution/runtime proof.

## Components

### Actions

**The Label Is the Target Rule.** `CStateActionButtonStyle` puts the target inside the actual `Button` label: a minimum width and height of (44pt), with the frontmatter horizontal action padding on text actions and no horizontal padding on icon-only actions. The capsule content shape follows that label. Back retains its (62pt) minimum inner label width, so the shared padding produces a minimum target of (94 × 44pt). Do not add a large decorative frame outside a smaller clickable label.

`CStateControls` installs this style by default at the main window and Settings hosting boundaries. A new tool gets a place in a pane, not a window. A chat, a long form or a page of details opens in the side panel (`CSMacSide`), beside the pane it came from. From there it can fill the page or move to its own window. Only a short form, a confirmation or a sign-in is a dialog. Explicit primary, secondary and icon actions use the same style; there is no separate compact primary geometry. Primary labels use the shared semibold body role and white foreground over ember. Regular labels use medium body text and semantic primary foreground; destructive regular actions retain semantic red. Native list/card navigation, tabs, pickers and switches keep their semantic interaction.

On macOS 26 and iOS 26, the style applies `.glassEffect(.regular.interactive(), in: .capsule)`; prominent actions add ember backing and glass tint. Reduce Transparency or increased contrast selects an opaque capsule. Earlier systems also use that opaque fallback. Its inset primary-color outline is (1pt), at opacity (0.18) normally and (0.65) with increased contrast. Enabled pressed opacity is (0.8), disabled opacity is (0.45), and authored press scaling is (0.98) with an ease-out duration of (0.12s). Reduce Motion removes the custom scaling and animation. Preserve native button roles, keyboard shortcuts, focus, disabled states, model permissions and draft guards.

Refresh is a shared circular icon action in the toolbar, with an accessible name and help text. Its symbol is (16pt) in a (20 × 20pt) inner frame; the style supplies the (44 × 44pt) target. Server destinations disable Refresh while their API model is busy or no connection is selected. AI, Devices and This Mac keep Refresh available without a connection; the toolbar and View menu's Cmd+R command target the selected local workspace. AI refreshes the shared agent model; Devices and This Mac sample the local device provider. Preserve destination routing when extending the shared toolbar.

### Status badges

A written status sits beside a (6pt) dot with the badge gap. The state color fills the dot and a background at opacity (0.10); the label keeps the main text color. Badges keep their horizontal size rather than squeezing labels into multiple lines.

### Operational rows

Incident, monitor, page and shift rows share the rail and baseline grammar. A symbol identifies the subject; the name leads; state and relevant actions sit at the trailing edge. Divider insets continue the text rail. Pressed rows use primary color at opacity (0.07) within the control radius. Native navigation pushes retain a clear Back action and concise detail controls.

### Navigation and connection choice

Use the exact light/dark `CStateWordmark` artwork at the frontmatter size, with no platform subtitle. Navigation is a small native sidebar `List` with monochrome SF Symbols, a minimum list row height of (32pt) and label content at least (28pt) high. Symbols retain a (20pt) column. Regular destination titles follow the shared body role; the selected title becomes semibold. The full row retains its rectangular hit area, native selection fill and selection semantics. The connection menu stays at the bottom and truncates a long connection name to one line.

Live MonitorBot connections expose Overview, Monitors, Incidents, Records and On call. Static status-page connections expose Overview, Components and Records. Keep that distinction in navigation rather than explaining it through repeated descriptions.

The Mac injection adds AI and Devices after the status-page destinations, with This Mac indented (16pt) beneath Devices. The list contains destination rows only; no standalone divider or empty selectable separator row interrupts keyboard navigation. Devices contains a single navigable This Mac row. These destinations remain usable without a connection. The shared client's default initializer keeps its existing navigation; the local tools are a Mac integration.

**The Enabled Destination Rule.** Apply the same foreground resolver directly to each sidebar title and symbol. On macOS 14 and newer, use opaque semantic `NSColor.labelColor` for standard backgrounds to suppress washed-out vibrancy, and native primary styling when `backgroundProminence` is increased. The gated macOS 13 fallback uses native primary for selection and semantic label color for unselected rows. Keep enabled destinations visually distinct from disabled controls without overriding native selection fill.

The list is named Navigation. Each destination exposes one accessibility name; its decorative symbol is hidden and child accessibility elements are ignored in favor of that named row. Preserve native `List` selection and arrow-key behavior, plus the app text-size choices. Semibold selection and native selected-row semantics accompany color.

**The Recoverable Workspace Rule.** Bind split-view visibility to the shared window state. Keep an explicit circular sidebar action in the toolbar when the sidebar is visible or collapsed, with an accessible Show Sidebar or Hide Sidebar name. View → Toggle Sidebar (Ctrl+Cmd+S) changes the same binding. Detail Back remains a separate labelled control; hiding a column must not remove the way to reopen it.

The sidebar symbol uses a (20 × 20pt) inner frame within the shared (44 × 44pt) circular action. Monitor and incident detail share a capsule Back label with a chevron, the shared minimum (94 × 44pt) target, the medium body role and Cmd+[. Preserve native hover, pressed, focus and accessibility behavior. The automatic sidebar toggle is removed on macOS 14 and newer; macOS 13 retains its native fallback alongside the explicit control. Compilation for the minimum OS does not establish that fallback's rendered chrome.

Mac detail navigation also supports local AppKit trackpad swipe tracking. A predominantly horizontal back gesture follows progress, then commits or cancels; Reduce Motion removes the content translation while retaining the directional cue and explicit Back control. Keep tracking scoped to the active detail and key window, with sheets, editable text and horizontal scrolling retaining their own interaction. Ordinary wheel, vertical, forward and momentum scrolling keep their normal paths. This describes the source behavior; physical trackpad tracking and cancellation still require hardware verification.

### Action confirmations

**The Outcome Has a Name Rule.** Successful actions name their result, rather than repeating a request or showing a generic saved message. Keep confirmation hosts on both the workspace root and pushed monitor/incident destinations so the active view can show the result. A dry run must remain distinct from publication.

Confirmations occupy a native bottom bar with a top divider, a semantic symbol, wrapping shared supporting text and an accessible circular dismiss action with a (44 × 44pt) target. Success uses the healthy color and expires after six seconds. Dry run uses the action color and remains until dismissed or replaced, with the explicit message “Dry run completed. Nothing was published.” Keep errors in the existing error presentation rather than treating them as successful confirmations.

Result labels follow the action: Monitor enabled, Monitor paused, Check run finished, Incident resolved, Page acknowledged, Page resolved, Cover accepted and Cover request sent. New records use their chosen type followed by published; appended public text reports Update published, while metadata-only edits report Details updated. A non-status record completed through detail reports Record completed. Preserve this distinction when changing composer labels or shared Mac/iOS feedback.

### Menu bar status and destinations

The root menu leads with attention, then Open cState and a contextual Post an incident action, followed by This Mac, Monitoring, My status and AI. Settings, Refresh Status, support and Quit remain familiar native commands. This Mac holds the existing awake, duration, display, cooling, agent-finish, Power and Network controls. Monitoring separates this Mac's connectivity from the selected connection and routes to Monitors or static Components, incidents/updates and the relevant dashboard or status page. My status opens schedules/pages and scoped cover requests. AI opens the integrated workspace and lists the running agents. Send File to iPhone sits in This Mac and in the File menu. Keep existing distribution exclusions: App Store menus do not gain direct-only display, cooling, shutdown or helper controls.

Attention is a written summary of the selected connection's last observation plus this Mac's offline or serious/critical thermal state. Its submenu includes the connection, checked time, explicit stale/error context and direct attention routes. An incident item opens that incident's detail. Active status-affecting incidents, unresolved pages and known down, unpaused monitors can request attention; unknown readings must remain uncertain. No connection, a failed or missing observation, an unknown status or data older than ninety seconds cannot become a clear result. Refresh attempts are spaced by thirty seconds while a selected connection is idle; manual Refresh Status can retry immediately. These intervals describe the existing observation policy, not a guaranteed live service.

**The Attention Before Session Rule.** The menu-bar indicator resolves attention before uncertainty, uncertainty before personal on-call state, and otherwise stays idle. Sleep and awake sessions belong inside This Mac; they do not displace operational attention. Adaptive symbols follow the summary, fixed icon choices remain the user's choice, and optional colored dots follow the same precedence. Written menu state and the tooltip keep meaning available when dots are hidden.

My status derives On call or Off call from the linked principal's member identifier and current shift interval, using the supplied time-zone offsets with an inclusive start and exclusive end. Current shifts expose their title and localized end time. Stale or failed data, an unlinked identity, a static connection and no connection retain distinct truthful states. A local availability switch must not impersonate an edited rotation. Post and Request cover remain governed by the existing write/respond scopes and busy state.

**The One Observation Rule.** The AppDelegate-owned connection model feeds both the menu and shared Mac window. Typed pending requests carry a destination, incident identifier, compose, cover or connection action into that window; direct actions must retain their subject. Window → Open cState and Dock reopening lead to the shared app, while Operator tools stay reachable. Preserve the shared client's default model ownership on iOS and the existing static read-only boundary.

### Local AI tools

AI uses native small segmented selection for Agents, Sessions, Board, Skills and Automation. Agents shows concise Running and Sources sections with existing status badges and shared row rails. Sessions, Board and Skills reuse the shared agent model. Board grouping and Filters use native borderless menus; the Filters menu holds the existing source, project, folder, status, pinned and archived choices.

Embedded Automation starts with a head card: the state in words, the agents that run, the keep-awake switch and the 3D Mac. Under it, **When the agents finish** is a choice of `CSMacPosterChoice` tiles, and **Also** has flat rows with an icon and a native switch. Its body text and action labels honor the selected interface size. Keep the compact segmented control system-sized rather than drawing a custom tab strip. This integration does not change existing source-access permissions or grant them automatically.

### Browse skills

Browse (`CSMacSkillCatalog`) is a list to scan, with pictures to find a place in it. A skill has `CSCatalogTile`: an icon for the words in its name, and its maker in the corner. A maker has `CSMakerTile`. A filter that is on has the dark fill of a chip that is on (`CSFilterMenu`). Safety always has words beside its color. Below 500pt the columns go and the numbers move under the name.

Shared parts are in `CSMacKit`: `CSMacStagger` (rows of a new list come in one after the other, never after a key press), `CSMacSkeleton` (the shape of rows that load), `CSMacPickChip` (pick several), `CSMacFileTabs`, `CSMacTileStyle`, `CSMacBars` and `CSMacFadeEnd` (a line that scrolls to the side). An empty list says why and has a button for the next step.

A subject is a `CSMacPoster`: a flat field of a label color, the name at the top and a large icon that runs off the corner. Use it for a few places to go, not for filters. Its page starts with the same field (`CSMacPosterFace`), and the tile grows into it. Use `csMacSwap` when one part of a page replaces another.

When the empty list is the main thing on the page, give `CSMacEmpty` two icons in `behind`. It then stands in the middle of the pane, with a larger title and `CSMacFan`: an orange tile with two more that open behind it. An empty part inside a page keeps the small line.

An empty list and a list that still loads are not the same. Until the first read is done (`refreshedAt` is nil), show the shape of the content: `CSMacSkeleton` for rows, `CSMacBoardSkeleton` for the board. `CSMacBreathe` is the slow motion of such shapes, and stops when nobody can see it. On the board a card slides to its new place, except while the person types a search.

A page that needs an account or a paid workspace is a `CSMacGate`: three cards, a large title, one sentence, three points and the buttons, in the middle of the pane. Hide the search while the gate shows. `CSMacPosterChoice` is one choice of a few: the chosen tile has the color and a check, the others are grey. `CSLabelField` turns text into label chips. `CSMacTabsAndSearch` puts the search under the tabs when they do not fit in one line. `CSMacMenuButton` has a `compact` form with the icon only. `CSMacBattery` draws a battery with its real charge. Use it in place of a battery icon when the number is known.

### This Mac readings

Activity shows actual CPU and memory samples; Power uses existing IOKit battery and power telemetry; Cooling reads the existing signed-helper presentation. Numeric comparisons use monospaced digits. Optional readings remain visibly unavailable when the system cannot supply them. The local preview can show Signed Build Required, and the App Store build supplies no cooling snapshot; neither state should be replaced with invented values.

This Mac samples on entry, then every five seconds while the app is active. Refresh also samples on demand. The view installs no helper and requests no new permission. About this Mac keeps system version, processor count, thermal state and uptime behind a native disclosure. Sensor rows are disclosed only when the existing helper supplies them.

The Power page (`CStatePowerPage`) teaches with pictures and live numbers: one line of words for each part, and details in tooltips. It shows a number only when this Mac has a meter for it, and says so when it has none. The big number and its line change each second. All else changes together every three seconds, so the page is calm and costs little. In the 3D laptop (`MacPowerScene`) the parts are flat greys, and the picked part comes up and turns the action orange with its dots. When the charger can not keep up, the cable is orange and thicker, three orange lanes come from the battery, and a small bar shows the watts of both. The page then selects Charger, unless the person picked a part. The lid opens once, when the page opens. All motion stops with Reduce Motion, when the window is hidden, and while another app is in front. In the volts and amps picture the height is volts, the width is amps and the area is watts.

The Storage page (`CStateStoragePage`) draws the disk as the logo: the arc is what is in use, the opening is the free room, and the dot is the one button. Orange means "can go" and nothing else on this page. Folders use the five colors of `StorageHue` in a fixed order, and everything after them is grey. The colors pass the checks for color-blind people next to each other and next to orange, on both card colors, so do not add a yellow or a red. The list beside the map repeats each color beside a name. A color steps back with each ring, and a zoom fades from the old colors to the new ones.

The Network page (`CStateNetworkPage`) shows apps and companies first, and connections one click deeper. Words come before numbers: "Web, encrypted", not 443. The ribbons are the picture of the page: their width is the data, and their dots move the way the data moves. Ribbons are ink. Orange marks only what the pointer is on, what is chosen, and a port that the whole network can reach by accident. The rows keep their order while the pointer is over them. Bytes without an address show as "Without detail" and are never hidden. The page has no red, no map, no alerts and no count of trackers, because many connections are normal. Numbers here change at once: rolling digits are drawn frame by frame and cost a third of a core.

A number never loses a digit. In a narrow window a caption, a chip or the buttons go to the next line first (`ViewThatFits`, `csMacNarrow`). A row on a card with more than one button uses `CSMacCardRow` for its light: the hover color of `CSMacRowStyle` is for the page and does not show on a card. `CSMacEnter` goes into a row, `CSMacCheck` picks it, `CSMacCrumbs` shows the way back, and `CSMacTray` holds what is picked.

`CSAgentMark` draws every agent logo, on the Mac and the iPhone, in the color of the agent. It is the only place that knows these colors. On an orange button the logo is black. No agent gets green, amber or red, because those show service status.

The 3D Mac on This Mac (`MacModelScene`) shows state, not decoration: the screen is orange while the Mac stays awake, and the lid is low when it may run closed. `MacMiniDesktop` draws the desktop on its screen. Its Dock has the icons that this Mac shows for its own apps, never redrawn ones, and its cState window shows real values. Its Finder, Safari, Terminal and Trash windows are pictures: they never show files or run a command. The Mac comes nearer while the pointer is on the screen, but stays tilted. It draws only while something moves.

Shared parts for pages like this are in `CSMacKit`: `CSMacFigure` (a label over a number), `CSMacMeter` (a thin bar in a list), `CSMacSlider`, `CSMacLiveLine` (a line that slides with the time) and `CSMacPowerFlow` (dots on a line or around a loop). Core Animation moves the last two. Do not redraw a SwiftUI view for each frame.

Motion costs power, so cState has four rules for it. A number that changes by itself does not roll and has no spring: use `Text` with `monospacedDigit()`. `CSMacCount` is for a number that changes because the person did something. A motion without an end goes into `CSMacEndless`, which runs it only while the person can see it and cState is in front. A page that reads something every few seconds starts and stops with `.csMacSeen`, not with `onAppear`, because a closed window keeps its views. What changes each second gets its own small view, so the rest of the page does not draw again.

Readings use `CSMacStatTile` in `CStateMacTiles`: ink on the card color, one number, one small picture. A line is for what changes by the second (CPU, swap traffic, network, heat). `CSMacBlocks` is for how full something is (memory, storage), and never fills the last block below 100%. The battery is one line with `CSMacPowerFlow`: green when plugged in, dots that run faster with more watts, still with Reduce Motion. Memory follows the memory pressure of macOS, not the used part. Orange appears only as `CSMacAttentionDot` and in the picture of a tile that needs attention, with a line of words and a **Seen** button.

### Floating Panel

- One row does one thing: `CSMacCopyRow` copies, and its tooltip shows the text. Every icon button has a tooltip. Actions inside an open prompt have words.
- A long list turns pages with `CSMacPages`. The last page keeps its height, so the arrows stay under the pointer.
- A tab change fades the new content in for 0.14 s. The header and tabs never move inside the window. The window height follows in 0.16 s.
- Every row, tile and card has a right-click menu with the actions its buttons already have. Delete stays last, and keeps its Undo or its question.
- Tiles have three sizes, and `CSPanelTileEditor` shows the real tiles to move, resize, remove and add. Tabs and controls that a person can choose use `CSMacReorderList`. The gear and Settings show the same `CSPanelCustomize`.

### Forms and sheets

Text fields, secure fields, pickers, toggles and date pickers remain native controls. Confirmation actions retain native `Button` semantics with the shared action style. Connection and monitor editors use grouped forms in sheets, with a shared (560pt) form width and content-rail padding. The incident composer uses the separate scrollable-sheet arrangement below. Incident drafts prevent interactive dismissal and require a discard choice when content exists. Preserve those states when changing the presentation.

### Add a status page

`CSStepFlow` is the frame of every flow that adds something: a picture on top, one question for each step, Back and one ember button. `CSPageStage` is the picture of a status page: monitors, files, host and the page itself, on a flat orange field. The add flow, the settings of a page and the empty states draw the same one. In settings each part is a button.

- A part that is not connected yet is pale, with dots to the next one. The line becomes solid when both ends are there. Its length comes from the state, so motion can never leave it behind.
- One dot travels to the page once, at the end. A change from the keyboard has no motion, and Reduce Motion keeps only the fade.
- Host tiles use `CSMarkTiles`. The chosen one is yellow with a check. A long name gets smaller, and the tiles stay equally high.
- When the workspace already has the page, the main button is **Open it**. Never leave a pale button without a reason that the person can see.

### Incident list and detail

Search sits beside a native Filters menu. All, Active, Resolved and Archived use native segmented selection; severity, type, component, pinned-only and date order remain in the menu. The count and Clear filters reflect current matches; the latter resets the complete filter state. Empty and no-match states use concise supporting text. Search matches titles, summaries and affected names, while date order defaults to newest first. Search prompts use the explicit supporting-text asset.

Incident rows lead with a type symbol and semibold wrapping title, then a supporting reported date. A pin appears only for pinned records; the trailing state badge remains concise. Keep this factual row structure rather than adding explanatory descriptions. Detail retains the same sidebar and a labelled capsule Back action, then state, type, reported date, affected components and the rendered update. Post an update and Resolve incident use the shared capsule actions. Native focus, Back (Cmd+[) and the existing dashboard link remain available.

### Incident composer and component catalogue

The title leads the form. Type, State and conditional Severity follow on a shared leading rail; affected components and the update editor come next. More options discloses summary, pinning, reported date for new records and contextual maintenance dates. Form labels honor the shared text scale, while native field chrome and picker labels remain platform-owned. The Mac footer stays outside the form scroll view, with shared capsule Cancel and prominent ember Publish actions. The action changes to Publish update when appending text and Save changes for metadata-only edits; Cmd+Return invokes the enabled action. Preserve disabled, progress and validation states.

Choose opens a searchable native component popover with checkboxes and categories. Its observed catalogue updates while the popover is open; loading, error/retry, empty and no-match states remain distinct. Existing selected names survive a catalogue refresh, including names absent from the current catalogue. The search prompt and category headers use explicit supporting colors in both appearances, rather than faint default placeholders. Done closes the picker without discarding selection.

**The Reachable Publish Rule.** Keep the Mac composer actions in a fixed native footer and let its form scroll. Larger text and expanded options must not push the only Publish action out of reach.

### Markdown composition

Formatting controls act on the current text selection and preserve native undo. The toolbar offers bold, italic, heading, bulleted and numbered lists, quote, link, inline code and fenced code. Symbols are fixed (14pt) within (44 × 44pt) circular action targets and shared (8pt) gaps. All nine actions fit in the reviewed Mac formatting row; its horizontal scroll container retains overflow access. Write/Preview remains a native segmented picker beside the Update label, above the formatting row. The shared source specifies the same target minimum for iOS, without establishing rendered iOS proof. Formatting becomes disabled in Preview, while the underlying text view remains mounted to preserve selection and undo history.

The editor and preview each have a (200pt) content viewport. The native text view owns text background, selection, keyboard editing and undo. The shared renderer shows inline Markdown, headings, lists, quotes, fenced code and dividers. It is a native subset: preview is not a guarantee of full Hugo rendering equivalence. Incident detail uses the same renderer.

Edits retain the frozen record revision while background snapshots refresh. Publishing an update appends to the existing public body; metadata-only edits keep it intact. Existing metadata, draft-discard protection, native undo and the current revision/idempotency contract remain part of the editor behavior. Static status-page mode continues to expose its existing read-only destinations; an incident composer does not add a MonitorBot write dependency to static cState.

Dry runs retain the editor and draft. Their confirmation stays in the fixed Mac action footer, or the shared iOS editor's bottom inset, so it is reachable without scrolling through the message. Applied, dry-run and failed outcomes remain distinct; background refresh does not release an outstanding write's exclusion. Connection choice persists, and initial incident-notification routing is consumed once per presentation. Verification limits for this refinement are recorded in `../cstate/plans/019-v7-progress-fixes.md`.

### Appearance preferences

Settings opens through the standard cState menu command (Cmd+,). Dock and Menu bar visibility remain independent native toggles. Text size uses Standard, Larger and Largest in a segmented picker, sharing storage with View commands (Cmd+plus, Cmd+minus and Cmd+0).

Icon choices use `CStateActionButtonStyle(prominent: isSelected)` with a semibold symbol (17pt), a small-label name and a minimum inner label height of (50pt). Selected capsules use the same ember backing and white foreground as primary actions; unselected capsules use the neutral action material. The shared opacity, press, accessibility fallback and focus behavior apply. Keep the named button and selected accessibility trait. Status-dot emphasis becomes disabled when colored dots are off.

## Do's and Don'ts

### Do:
- **Do** preserve the exact cState wordmark and layered mark geometry.
- **Do** align operational names, column labels and inset dividers on the shared text rail.
- **Do** keep long names readable at Standard, Larger and Largest in both appearances.
- **Do** use semantic asset pairs and written operational states.
- **Never** use the symbol `·` to separate text that a person can see. Write natural words, a comma, or separate lines. Do not use `•`, `|` or a dash in its place.
- **Do** use native controls, SF Symbols, focus behavior, menu commands and grouped forms.
- **Do** keep local AI and device navigation available without a status-page connection and route Refresh to the selected destination.
- **Do** preserve truthful unavailable hardware states and the existing helper and source-permission boundaries.
- **Do** keep Dock and Menu bar visibility independent in Appearance.
- **Do** keep incident actions reachable in the fixed footer, with native selection, undo and draft protection.
- **Do** retain incident history and metadata, the frozen edit revision and static-mode isolation.
- **Do** keep menu attention, uncertainty, personal shifts and direct destinations grounded in the same selected-connection observation as the Mac window.
- **Do** leave menu typography, material, spacing, focus and submenu geometry to AppKit.
- **Do** keep sidebar recovery separate from detail Back and name each action's actual outcome in its active destination.
- **Do** resolve sidebar titles and symbols together, preserve native selection and give every destination one accessibility name.
- **Do** use the shared capsule/circle action style with label-contained targets and the opaque accessibility fallback.

### Don't:
- **Don't** add descriptions to cards or rows, repeated body titles, platform subtitles or unnecessary secondary labels.
- **Don't** turn Monitoring, Agents, embedded Automation or This Mac sections into dashboard cards or add decorative interface shadows.
- **Don't** replace native materials, field geometry or focus treatment with web approximations.
- **Don't** substitute a font glyph or a newly drawn letter for the cState identity.
- **Don't** equate the native Markdown subset with full Hugo rendering or source-level iOS controls with rendered iOS proof.
- **Don't** treat the reviewed local integration as proof of resizing, unreviewed menus, iOS, iCloud, signed-helper or distribution behavior.
- **Don't** label stale, failed, disconnected or unknown observations as clear, or substitute a local toggle for real on-call membership.
- **Don't** report a dry run as publication or let its confirmation expire as if it were an ordinary success.
- **Don't** force white sidebar symbols from selection alone or insert empty selectable rows to separate destinations.
- **Don't** extend control glass to operational content or replace native list/card navigation, tabs, pickers or switches with capsule action buttons.

The source authority is `Sources/CState/MonitorBotView.swift`, `CStateNavigationSupport.swift`, `MonitorBotIncidentEditor.swift`, `CStatePreferences.swift`, `CStateLocalWorkspace.swift`, `MonitorBotWindowController.swift`, the scoped `OperatorAIWorkspace`, `OperatorViewModel.swift`, `PreferencesWindowController.swift`, `CStateHistory.swift`, `CStateThisMacCards.swift`, `CStateDevicesPane.swift`, `ApplicationMenu.swift`, `main.swift`, `CStateMenuSummary.swift`, `StatusBarAppearance.swift`, the `CState*.colorset` assets and the layered icon files. Local snapshots and actions remain owned by the shared agent model and the device provider. The reviewed visual record includes `.impeccable/review/aligned-light-minimum.png`, `aligned-dark.png`, `aligned-largest-dark.png`, `aligned-long-largest.png`, `aligned-detail.png`, `aligned-settings-dark.png` and the three `icon-composer-*.png` captures. The original aligned Settings capture predates the two visibility toggles; the later glass Settings captures record their current arrangement.

The AI/Devices extension is recorded by the native (760 × 580) captures `ai-devices-this-mac-light-final.png`, `ai-devices-this-mac-dark-final.png`, `ai-devices-this-mac-largest-dark-final.png`, `ai-devices-list-light-final.png`, `ai-devices-ai-light-final.png`, `ai-devices-ai-largest-dark-final.png`, `ai-devices-automation-largest-dark-verified.png`, `ai-devices-automation-largest-light-verified.png` and `ai-devices-automation-standard-light-verified.png` in `.impeccable/review/`. The final finish review marked the scoped correction ship after Automation body and bordered-button labels were verified at Largest in light and dark, with no visible regressions in the supplied captures. Native source/client tests and the final Mac Xcode build passed. This is a scoped review, not whole-app certification; signed-helper operation, iCloud, distribution and iOS GUI behavior remain unproved. No detector applies to this native surface, and the extension adds no shipping raster assets. Private Board titles and prompts are excluded from the repository visual record.

The incident extension is grounded in the full-shell native captures `incidents-light-final.png`, `incidents-dark-final.png`, `incidents-largest-dark-final.png`, `incident-filters-light-final.png` and `incident-detail-light-final.png`, together with the native sheets `incident-editor-light-final.png`, `incident-preview-light-final.png`, `incident-components-light-final.png` and `incident-editor-largest-dark-final.png`, all in `.impeccable/review/`. The component-popover capture was refreshed after its search prompt and category headers switched to explicit supporting colors. These establish the supplied Mac list, open filter menu, composer, preview, component picker and detail states; the Largest/dark captures establish their displayed list and editor layouts. The scoped finish review reached its Mac review ceiling after the component contrast correction and this documentation refresh. This is not whole-app, iOS GUI, service-delivery or distribution certification. The native detector does not apply. The extension adds no shipping raster assets and preserves the existing v7/static boundaries.

The menu extension is grounded in the full-shell native (760 × 580) captures `menu-bar-light.png`, `menu-bar-dark.png`, `menu-bar-this-mac-light.png`, `menu-bar-network-light.png`, `menu-bar-my-status-light.png`, `menu-bar-ai-light.png`, `menu-bar-attention-dark.png` and `menu-bar-quiet-dark.png` in `.impeccable/review/`, together with `Sources/CState/main.swift`, `CStateMenuSummary.swift`, `StatusBarAppearance.swift`, `MonitorBotWindowController.swift`, `MonitorBotView.swift` and `ApplicationMenu.swift`. The preview-only Window → Open cState Menu command anchors the actual menu inside the native window; shipping uses that same `NSMenu` as `NSStatusItem.menu`. The captures establish the displayed root and submenu states, native typography/material and full-shell context. They do not establish global menu-bar placement or icon rendering. Linked-identity/shift and indicator precedence are source-and-test evidence; the supplied My status capture displays Identity not linked. The fresh five-section finish review returned SHIP with zero material fixes. Native tests and Mac/iOS SDK builds passed; SDK compilation does not establish iOS GUI behavior. No provider/helper operation, distribution or publication is certified. The native detector does not apply, and no shipping raster asset is added.

The navigation extension follows the final Native navigation recovery contract in `.impeccable/surfaces/sources-cstate-monitorbotview-swift.md` and the native captures `navigation-expanded-light.png`, `navigation-expanded-dark.png`, `navigation-collapsed-light.png`, `navigation-collapsed-dark.png`, `navigation-detail-light.png`, `navigation-detail-dark.png`, `navigation-feedback-light.png`, `navigation-feedback-dark.png` and `navigation-largest-light.png` in `.impeccable/review/`. The finish reviewer opened the original user captures and all nine final captures and returned SHIP with no material fixes for this Mac visual scope. These establish the displayed expanded/collapsed sidebar, labelled detail Back, confirmation and Largest/light states. The macOS 13 minimum-target build passed; actual macOS 13 chrome and physical trackpad progress/cancellation remain unverified. Shared iOS feedback is source/build scope, without rendered iOS proof. This is an existing-world refinement with no new identity, comp or shipping raster; service delivery, helper operation and distribution remain outside the evidence.

The sidebar accessibility refinement follows the final Sidebar accessibility contract in `.impeccable/surfaces/sources-cstate-monitorbotview-swift.md`, `CStateSidebarLabel`, `CStateSidebarContrast` and `CStateSidebarForeground` in `Sources/CState/MonitorBotView.swift`, and the scoped report `../cstate/plans/016-v7-sidebar-accessibility.md`. Its final native captures are `sidebar-light.png`, `sidebar-dark.png`, `sidebar-largest-light.png`, `sidebar-contrast-light.png`, `sidebar-contrast-dark.png` and `sidebar-nonkey-light.png` in `.impeccable/review/`. The finish reviewer opened the original user sidebar capture first, then all six final captures, and returned SHIP with no material fixes. Native keyboard and accessibility-tree checks found eight named destinations and no empty selectable rows. Representative pixel samples found text at least (5:1) and symbols at least (3.1:1); these are evidence for the sampled states, not whole-app WCAG certification. The contrast appearances and non-key window subclass are test-only previews, not production settings or new interaction patterns; no global macOS setting was changed. The non-key capture retains orange selection and does not establish a neutral gray selection fill. Full VoiceOver speech/rotor behavior and actual macOS 13 runtime appearance remain unverified. No new identity, comp or shipping raster is introduced.

The rounded-control extension follows the final Rounded controls and Liquid Glass contract in `.impeccable/surfaces/sources-cstate-monitorbotview-swift.md` and `../cstate/plans/017-v7-glass-controls.md`. Its ten native captures in `.impeccable/review/` are `glass-monitor-light.png`, `glass-monitor-dark.png`, `glass-incident-light.png`, `glass-incident-dark.png`, `glass-composer-light.png`, `glass-settings-light.png`, `glass-settings-dark.png`, `glass-ai-light.png`, `glass-largest-dark.png` and `glass-opaque-fallback.png`. The visual review found no UI fixes; the remaining persistence correction reconciles this system record and its inline component references. The fallback capture forces the exact opaque/low-motion/high-outline component policy in a preview build; it does not establish actual OS preference-toggle transitions or older-system rendering. Full VoiceOver, physical trackpad progress/cancellation, macOS 13 runtime appearance and rendered iOS remain unverified. Representative contrast samples for primary, secondary and Back labels are scoped evidence, not whole-app WCAG certification. Preview flags and capture pixel dimensions are not design tokens or production requirements. The pass adds no new identity, comp, content glass panels, verbose copy or shipping raster asset.

The JSON sidecar's HTML snippets are portable references to native components; macOS remains authoritative for native control rendering.
