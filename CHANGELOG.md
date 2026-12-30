# Changelog

## 7.0.0 (54) — 2026-12-30

- Every part of cState now starts from version 7.0.0: the apps, Monitor, the `cstate` command and the widgets.
- **Choose your sidebar.** Right-click a page in the sidebar to hide it, or choose **Edit Sidebar…** to hide pages and change the order. **Settings → Appearance** opens the same window. It replaces the **Skills** switch.
- The first steps ask what you want to see. What you did not pick, such as AI, Prompts or Skills, starts hidden. You can turn anything on or off there.
- The owner of a workspace can hide places for everyone on the web. Your own choice on this Mac comes first.
- A hidden page keeps its data, and an alert still opens it. Without Security, its findings also leave Overview, the Inbox and the menu bar.
- **Fixed: no alert on the iPhone when a site went down.** When cState Cloud cannot send an alert, this Mac sends it through your private iCloud, and says when the problem ends. Update cState on the iPhone too.
- **Your browser** can look at the monitors and alerts on this Mac: open **Your computers** on cloud.cstate.app. It cannot change anything. For paid workspaces.
- **Ask before a new device or browser connects** is a new switch in **Settings → Where monitors run**. It is off, so your devices connect by themselves. When it is on, the question shows in the Inbox.
- **Settings → Remote control** always shows what macOS allows: **See the screen** and **Click and type**. **Set up…** opens a window with the steps in pictures, next to System Settings. The window says when you are done.
- When you turn on **Screen** or **Control** and macOS still blocks it, the steps open at once.
- The page of an iPhone in **Devices** has a button to **Remote control**.
- Fixed: the button for a missing macOS permission showed only for a few minutes after a phone used the screen.
- **iCloud sync is end-to-end encrypted.** Your devices lock prompts, files, commands, status and messages before they go to iCloud. The key is in your iCloud Keychain, so leave **Passwords** on in your iCloud settings. Update cState on all your devices: older versions cannot read the locked data, and a Mac refuses commands and files without a lock.
- The menu bar, the floating panel, **Go to** and Shortcuts list your prompts in the order that you chose in **Prompts**: most used, recently changed or name. Favorites still come first in the menu bar and the floating panel. The panel no longer has its own **Most used** order.
- **Needs you** in the Inbox has one meaning now. The tab, the number in the sidebar and the floating panel all show the same count.
- Chats that waited before you started cState for the first time are under **Earlier** in **All**. The question of an agent that no longer runs closes itself after a day and moves to **Session ended**. A question of an agent that still runs always stays, however old it is.
- Each Inbox row has one button and a menu with words: open, mark as read, snooze and mark as done.
- When the first question arrives and no iPhone is connected, the Inbox shows once how to get questions on your iPhone.
- **AI → Agents** says if this Mac can sleep while an agent works, and has the switch for it. The switch also says what happens on battery and with the lid closed.
- **Resolve** no longer appears under the pointer right after **Acknowledge**. When the check still fails, cState asks before it resolves the page.
- **All clear** shows only when every server and computer has answered. Otherwise cState says which one did not.
- The first steps fit in a small window and on a small display. When you choose only monitors, they end in **Monitors**.
- Lines of text use words and commas in place of dots between facts.
- **Get Solo in the App Store.** Choose a workspace in **Settings → Account** and subscribe with your Apple Account. Solo is for one person, with 3 websites and 10 cloud monitors. Only in the Mac App Store version.
- The **Billing** button is gone for Enterprise workspaces, which pay by invoice. In the App Store app it shows only when you pay on the web.
- **Skill links:** people who open your link to a skill can now download all its files, without an account. On Solo this is how you share, because a Solo workspace has no other members.
- **Add a status page** now asks for what it needs: the page, its host, where its files are, and which monitor watches each service. cState finds the title, the services and often the host from the address. You can also start a new page, with the steps for each host.
- A workspace has one list of status pages, the same on every device and on the web. Click a part of the picture in the settings of a page to change it.
- A monitor on any of your computers can now report to any page of the workspace. When a second computer runs the same check, the page still gets one incident.
- **Six new widgets:** Status, Monitors, On call, Mac, Devices and AI usage. They have the same names and look on iPhone, iPad and Mac.
- **One Mac widget** with one to four values: battery, heat, power, fan, CPU, memory or agents. Control-click the widget and choose **Edit** to change them.
- **Monitors** shows what is down first, or only the monitors that you choose. **On call** shows who is on call, until when, and who is next.
- A widget with old data says so, and never says that all is well. A click opens what the widget shows.
- **Devices** takes the place of Macs and Batteries. Add it again.
- Fixed: the Status widget could name a person as on call when no shift was on.
- Fixed: **Your charger is too weak** came while the charger was strong enough, for example with a full battery. Now this Mac must use about as much as the charger can give, and the battery must lose at least 1% in 10 minutes. The iPhone and your other Macs follow the same rule.
- Fixed: **Low battery** came for a Mac at 20% or less that was plugged in but did not charge yet.
- Fixed: **A chat uses far more than usual** came for normal bursts of work. Now a chat must use five times a normal hour within 10 minutes.
- Fixed: **An agent waits for me** could come for old questions after cState started, two times for one question, or for a chat that you had open after the question.
- **This Mac is too hot** waits for one minute of heat, and ends after two cool minutes. Before, Monitor could get "too hot" and "cooled down" again and again.
- **Disk almost full** now counts the space that macOS frees by itself, as Finder does. The limit is 50 GB, or 10% of a disk under 500 GB. You can pick another one in **Devices → Alerts → Disk limit**.
- **Disk fills fast** is new. It comes when the disk loses 10 GB or more in 10 minutes, does not stop, and gets to your limit within half an hour.
- **Devices → Alerts → Disk space** sends a notification for both. It is off until you turn it on.
- The menu calls a monitor **Down** after two failed checks. After one, it says that a check failed and that it waits for the next.
- Fixed: "is new again" could name a reset in the past as the next one.

## 2.5.0 (52) — 2026-12-29

- Fixed: **Restart** and **Shut Down** from another device never worked, and said nothing. Allow it one time on this Mac: **Settings → Remote control → Restart and shut down**.
- cState closes the apps first. When some stay open, the other device names them and can force quit them.
- **Your other Macs:** each action shows its steps, the way it travels and its end. Restart and Shut Down have a **Force** option.
- A cooling change from another device now says what the fans really do. Before, it said "completed" at once.
- Fixed: a sleep, restart or shutdown could start before the answer reached the other device.

## 2.5.0 (51) — 2026-12-29

- Fixed: after an update of cState, the monitor program could go on with the old code until the Mac restarted. Now cState replaces it when it opens. The checks pause for a few seconds, and your monitors and open terminals stay.

## 2.5.0 (50) — 2026-12-28

- **Shortcuts that ask something** now work from the iPhone. The menu, text field or confirmation of the shortcut shows on the phone, and you answer it there. This needs **Screen** and **Control** for the phone in **Settings → Remote control**.
- A shortcut that a phone starts has no time limit any more. Before, cState stopped it after 105 seconds.
- The phone shows the icon and color that each shortcut has in Shortcuts. macOS asks one time if cState may use **Shortcuts Events** for this.
- **Uptime:** see the time up, down and not checked, and every outage with its start, end and reason. In the chart, red is down and grey is not checked. Zoom with the buttons, a pinch, or a click on an outage. A pinch needs macOS 14.
- **Security → Servers:** rename a server, mark an open port as expected, and load more packages and events. The newest event is at the top now.
- **Settings → About** no longer has the line "Icons by Phosphor". The third-party notices name it.

## 2.5.0 (49) — 2026-12-28

- **All settings are on one page.** **Settings** in the sidebar now has every tab: Account, Appearance, General, Panel, Automation, Agents, Safety, Data & iPhone, Remote control and About. Before, all but Account were in a second window that the sidebar did not mention. ⌘, and the menu bar open the same page.
- Fixed: on a wide window, sheets such as **Passkeys** were squeezed to the left.
- Fixed: a page that you opened from the menu bar did not show when the main window was closed.
- **Settings → Remote control → Terminals** lists the shells that your phone started. **Continue here** opens one in a window with its output, and **End…** stops it.
- The phone can send a terminal to this Mac, and take it back. In the window, press Return to get it again.
- The phone gets the icons of your apps and the names of the apps that use the sound.
- Fixed: the volume slider on the phone could fail with "Too many requests wait for this Mac".
- **Security → Servers** shows services that should run and do not, such as Supervisor, cron, nginx or a database. New findings name a crashed Supervisor program, an unused Supervisor, and OPcache that is off. Needs the newest cState Monitor.
- **Snooze a finding** for 1 or 8 hours, a day, a week, 30 days, until your own date and time, or **until it is fixed**. When the time is over and the problem is still there, you get the alert again. **Dismiss** keeps it quiet for good. "Until it is fixed" needs the newest cState Monitor.
- **Settings → About:** the version, the license, the notices for the code of others, and links to the website, the documentation, what is new, GitHub, help and the legal pages.

## 2.5.0 (48) — 2026-12-28

- **Your own devices connect by themselves.** An iPhone, iPad or Mac that is signed in to your account can use this Mac without a code: monitors, sessions, sleep and lock. **Settings → Remote control** still decides about the screen, the terminal and local sites, for each device.
- A device that signs out, or that you remove under **Devices with access**, loses that access. One that you connected with a code keeps it when it signs out.
- **Monitors are there at once.** cState keeps the last answer of each Mac, server and status page, and shows it when one of them does not answer.

## Unreleased remote control — 2026-12-27

- **⌘S** shows or hides the sidebar, from any place in the window. ⌃⌘S works too. In a form, ⌘S saves.
- **⌘R** always refreshes the open page. **⌘=** makes text larger without Shift.
- Fixed: two sidebar buttons showed when the sidebar was hidden.
- **Settings → Remote control:** choose what your iPhone or iPad may do on this Mac: shortcuts and apps, a terminal, local sites, the screen, and control. Everything is off at first, and cState asks for Touch ID. You see each session and can end all of them with **Stop everything**.
- **Shortcuts and apps:** run shortcuts, open and quit apps, change the volume, and move text between the clipboards.
- **Terminal:** the shell goes on when the phone loses its connection or cState updates.
- **Screen:** see a display, one window, or a virtual desktop in the shape of the phone. macOS asks for its own permissions, for a separate program with the name cState Remote. The App Store version does not have this.

## Unreleased connections and requests — 2026-12-27

- **Monitors:** a new kind, **MCP server**. It checks that the server answers, and tells you when its tools change.
- **AI → Automation → Connections** connects Claude Code, Codex, OpenCode, Claude or Cursor to cState with one button, also without Node.js. You see the exact change first. **Disconnect** ends the access at once. The App Store version shows only the connections of your account.
- **Inbox:** requests from Claude, ChatGPT and scripts that use your account. A post waits here until you approve it.
- **Inbox:** requests from agents that use the monitor on this Mac, also without a server.
- **Shortcuts:** list what is down, read, check, pause or resume a monitor, start a quiet time, acknowledge a page, get a prompt, and see who is on call and what needs you.

## Unreleased Blackout keeps the Mac unlocked — 2026-12-27

- **Blackout** while agents work turns your displays off but keeps the Mac unlocked, so agents can still use Chrome and other apps. External displays disconnect and go to standby; their windows move to the built-in display until you come back. The built-in display turns its backlight off. With the lid closed, the external display stays connected and turns black. Screenshots that agents take still show the apps.
- Move the mouse, touch the trackpad or press a key to light the screen again. When an agent moves the pointer, the screen stays black.
- With no agents at work, Blackout sleeps the display as before, and macOS locks the Mac as usual.

## Unreleased server names — 2026-12-26

- **Security → Servers:** a server that you add over SSH goes by its own name, unless you write another one.

## Unreleased motion and empty pages — 2026-12-26

- The rows of a list come in one after the other, and the selection of the sidebar slides. Reduce Motion and keyboard shortcuts turn this off.
- A page with nothing in it has a picture in the middle. A page that loads shows the shape of its content.
- Settings and other pages for reading start under the title of the page.
- Beside an open form, monitors and prompts keep their names whole.
- Fixed: a form that opened together with the window could stay blank.
- Fixed: an open detail stayed on screen when you chose another page in the sidebar.

## Unreleased edit a message, honest posts and vendors — 2026-12-25

- **AI chat:** edit an earlier message and go on from there, where the agent supports it.
- **Storage:** the page does not cover its own rows any more, and the row for full disk access fits.
- **A post** can say what works, what does not, what people can do now, when the next news comes and when the problem began.
- **Monitors** can ask you before they post on the status page.
- **Vendors:** your own check runs next to the status page of GitHub, Cloudflare, Claude and 24 others. One tap writes the post. Export the outages of a month.


## Unreleased faster board — 2026-12-24

- **AI → Board** opens much faster. Chats of Codex show first, and the chats of the Claude app follow.
- The board, the sessions and the agents show the shape of their content while they load. Before, the board looked empty and Sessions said "No sessions yet".
- Cards slide when they change column or order, and columns come in one after the other. Reduce Motion turns this off.

## Unreleased new license — 2026-12-24

- The source of cState for the Mac has the MPL-2.0 license in place of MIT. If you pass on a changed version, you share the files that you changed.

## Unreleased Security and status pages on this Mac — 2026-12-24

- **Security works without a server.** Turn it on in the Security pane. This Mac checks your domains, your code folders and your servers over SSH, also while cState is closed. You install nothing for it.
- **A git repository is a status page now.** Enter its address or choose its folder. You see its systems and posts, and each post becomes a commit that cState pushes with your git sign-in.
- **Servers over SSH:** Security → Servers → Add server. It reads packages, open ports and settings every 15 minutes and changes nothing.
- **The Inbox and notifications** show the alerts of this Mac: monitors and Security. Signed in to cState Cloud, a new monitor alerts your iPhone too.
- You can post an incident only when a status page is there. The form lists the systems of that page.
- The last step of a new monitor offers Security. **Add another** has its icon.
- A minimized window no longer looks like a closed one.
- **Monitors from before you signed in** are not lost. Monitors shows the ones that are in Local, and **Move here** brings them into the open workspace with their history.
- An open incident without a status page has **Resolve incident**, so it does not stay in the Inbox.
- A new server shows that the first look runs. When no report comes in two minutes, cState says what to check.

## Unreleased other Macs, wake, widgets and on call — 2026-12-24

- **Other Macs** have their own page: heat, power, fans, battery, every command and the history. They show in the sidebar too, and in the Inbox when their battery is low.
- **Wake a sleeping Mac.** When Wake for network access is on, this Mac sends it a wake packet on your network. A Mac on another network is woken by an awake Mac on that network. An iPhone uses such a Mac too.
- **Monitors** show uptime and answer time for the last hour, day or week. Failed checks show in red.
- **Approve or deny with a note.** Right-click a question from an agent, or use the note button. The note goes to the agent.
- **Incidents** filter by type, severity, component and pinned, and sort newest or oldest first.
- **On call** is editable: schedules, people, escalation steps and one-off shifts. You can decline or withdraw a cover, and page whoever is on call. It needs a cState Monitor with these features.
- **Workspace tools** in Settings: import monitors from another tool, save and restore a backup, subscribers, metrics, upstream services, component sync, the audit log, the maintenance calendar and plan limits. Each tool shows only with the right access.
- **Export** of all monitors under the Monitors table, and **Duplicate** on a monitor page. A copy starts paused.
- **Preview** in a new post shows the page as the server will write it.
- **Widgets** for your Macs, the batteries of your devices, and AI usage. On macOS 26, **Keep awake** and **Blackout** are also in Control Center.
- **Shortcuts** can keep another Mac awake, end that, turn its display off or on, lock it, sleep it, change its cooling, wake it, and read its status.
- **Notifications from cState Cloud.** A Mac signed in to cState Cloud gets pages, approvals and Security news as push notifications, also while the main window is closed. The same page or question never shows twice. This needs a build that is signed with the push right.

## Unreleased account tools — 2026-12-24

- **Settings → Where you are signed in** lists the browsers and apps of your account. Sign out one of them, or sign out everywhere else.
- **Settings → Join a workspace**: paste the link from an invitation email. You see the workspace and your role, then you join.
- Only the invited address can join. With another address, the app says so before you try.
- The owner of a workspace can **rename**, **transfer** and **delete** it in the workspace sheet. To delete, you type the name of the workspace.
- Signing out everywhere else, a transfer and a delete need a recent sign-in. The app asks you to sign in again, then does the change.

## Unreleased your data — 2026-12-24

- **Settings → Your data** is new. Without an account it works too, with the data of this Mac.
- **Export** makes one file with your account, workspaces, prompts, settings, and the monitors of your own computers. You see what it holds before you save it.
- Keys and tokens of your account are not in the file. Text that you wrote in a prompt is.
- Owners and editors can also export one workspace.
- **Import** adds prompts, skills and monitors from such a file. It first counts what is new, and you choose the parts and the place. It changes and deletes nothing, and the same file adds nothing twice.
- Imported monitors start paused. Some need their sign-in details again, and the app names them.
- **Delete account** says what goes and what stays, and offers an export first. Your prompts and monitors stay on your own devices.
- **Privacy Policy** and **Terms of Service** are in **Your data** and in the sign-in.
- Fixed: the invitation text said that a link works for 7 days. It works for 14 days.
- The privacy file, the App Store privacy details and the texts in Settings name cState Cloud next to iCloud. Feedback opens the help page of cstate.app.
- Fixed: Command 0 had two uses. It sets the text size back to normal, and the tenth page of the sidebar has no shortcut.

## Unreleased dropdowns that search and follow the text size — 2026-12-24

- A dropdown with more than 12 choices opens with a search field. The arrow keys, Return and Escape work. The skill list of **Share a skill** also has a filter for the agent and shows what each skill does.
- Dropdowns, date fields, steppers, switches, check boxes and buttons in Settings and in every form follow the text size of cState. Before, they kept the small system size.
- Fixed: with large text, the words in some form fields sat above their label.
- With large text or in a narrow panel, a control goes under its label. The Settings window grows with the text, so its tabs are not cut off.
- Fixed: when you moved a start date past the end date, the form showed a new end date and kept the old one.

## Unreleased answers from the iPhone — 2026-12-24

- An iPhone can answer an agent chat on this Mac. The answer runs with the settings of that chat, and what you type here stays. It works only while **Show agent questions in the iPhone Inbox** is on.
- cState refuses an answer while the agent still works on the last one, or while the Claude app has the chat open. The iPhone shows the reason.
- When an agent cannot start or stops at once, the reason shows and the question is open again. Before, the chat looked answered.
- While cState works in a chat, **Open on Mac** from the iPhone waits for the reply, because two programs in one chat can lose messages.
- Fixed: with very many chats, the state of the Mac was too large for cState Cloud and did not reach the iPhone. The oldest chats stay out now.
- Fixed: the Overview said "Nothing needs attention" while the server did not answer. It says "Not known now".
- Fixed: two monitors on one address with different ports had the same name. The name now has the port.
- New drawings in **Add a monitor**: the browser window has clean corners, and the icons are no longer cut off.
- A Mac or a server that you forget stays away. It does not come back with your account until you connect it again with a code.
- Fixed: after a change of workspace or status page, the old page could show under the new name for a moment.
- Fixed: a new monitor could show the job address of another monitor that appeared at the same moment, and give that one its backups.
- The first start has one orange button on each page. The way around a step is a quiet button.

## Unreleased other Macs in Devices — 2026-12-24

- Fixed: a Mac that reaches this Mac through your cState account showed only Online or Last seen. It now shows Awake, its agent sessions and its battery, like a Mac from iCloud.
- The battery of another Mac says Charging, Plugged in or Full, and when its charger is too weak.
- A device that a teammate shares shows its system, and its temperature when it is warm.
- An iPhone on the hotspot of another phone shows **Wi-Fi from a phone hotspot**.

## Unreleased monitors that run on your Mac — 2026-12-24

- **Add a monitor** has three steps: what to watch, where it runs, who gets the alert. The first check runs at once.
- A monitor can run on **this Mac**, without an account and without a server. **Keep watching when cState is closed** is on, so it goes on after you quit cState.
- **Add a server** gives you one command. Paste it on a Linux server, and the server shows up here. It needs no domain and no open port.
- **Backups.** Choose up to five other computers for a monitor. When the first one sleeps, is off or does not answer, the next one checks after about 45 seconds. It hands the results back later.
- **Settings → Where monitors run** lists your computers, the devices with access and the way to each one. Your devices reach them directly, with encryption. An encrypted relay helps when a network blocks that.
- Signed in to your account, a new iPhone or Mac shows up there. Press **Allow** once. No code is needed.
- **Everyone in the workspace sees it** shares a Mac or a server with your team. Teammates see only the monitors of that workspace. Access ends when you stop sharing or a person leaves.
- **Settings → Prompts → Keep my prompts in** chooses the place: automatic, your account, iCloud, one of your computers, or only this Mac. Without an account, your prompts sync through your own computers and iCloud.
- **Notifications → Channels** has **Alerts from**: each computer has its own channels. **My iPhone and iPad** sends its alerts as a push.
- The first start asks for a monitor first. A status page is a second, optional step.
- The Mac App Store version cannot run monitors on the Mac and has no direct connections.
- Fixed: the page of a monitor kept the checks from the first time you opened it. It now adds new checks while it is open.

## Unreleased AI usage and limits — 2026-12-24

- **AI → Usage** is new. It shows each limit of Claude and Codex: how much is used, when it is new again, and if it lasts until then.
- **Credits** shows what is left, what you use in a day and when they are gone. Add the date on which they expire, and cState says how much to use each day.
- **Next 14 days** lists resets, credits that expire and special offers. **Calendar file** saves them for your calendar.
- **Where it went** lists the chats, projects, skills, models and MCP servers that used the most, today, this week or in 30 days. Costs are at API prices. Your plan is not billed this way.
- **Worth a look** names what you can change: a long chat, a costly model for small work, credits that expire unused, an agent that has room.
- **Planned work** keeps a list of work for later. cState says if it fits now, after a reset, or with another agent. Work can start by itself when it fits.
- **Your plan** compares your weeks with the $20, $100 and $200 plans of Claude.
- **AI → Automation → Tell me** is new. One message comes when all agents finished, on this Mac, in the Inbox and on your iPhone. Other switches tell you about limits, credits and a chat that uses far more than usual. A report comes on Monday.
- An open Claude chat that does nothing no longer counts as a working agent. It does not keep the Mac awake, and **When the agents finish** now works with the Claude app.
- The old token number of a Codex chat was wrong and is gone. Tokens now come from the count of each answer.
- The Mac App Store version cannot start `claude` or `codex`. It shows the Codex limits from the logs, and no Claude limits.

## Unreleased swipe forward — 2026-12-24

- After you go back, swipe with two fingers to the left to open that page again. **Go > Forward** (⌘]) does the same.
- It goes forward through more than one page. When you open another page, the way forward is gone.

## Unreleased keep awake choices and a faster Skills page — 2026-12-24

- **Keep this Mac awake** is a menu now. Choose a time, **Until I turn it off**, or an automatic choice.
- The automatic choices are **While AI agents work**, **While Monitor runs on this Mac** and **While plugged in**. You can pick more than one.
- The row says why the Mac is awake now. The menu bar has the same automatic choices.
- **Skills** opens at once, also with hundreds of skills. Before, the window could stop for two to three seconds.

## Unreleased where a prompt is kept — 2026-12-24

- A shared prompt shows the mark of its workspace. Point at it to see who has the prompt.
- A prompt that does not sync shows **Only this Mac** with a crossed-out cloud. Your own synced prompts have no mark.
- A new filter lists the prompts of one place: **All my devices**, a workspace, or **Only this Mac**.
- The card "Your notes are prompts now" is gone. A prompt from an old note still syncs from its menu.
- The buttons of a prompt, a monitor and an incident wrap in a narrow window. Before, each one took its own line.

## Unreleased more battery readings — 2026-12-24

- The battery row of an iPhone or iPad says what started the last check: a widget, a shortcut, cState Cloud, iOS or the open app.
- Its page has a new part, **Battery readings**. It shows in which of the last 24 hours cState read the battery, and what is set up there for more.
- **Send steps** sends the steps for a widget, the shortcut or Background App Refresh to the device as a notification.
- **Devices** shows a card when a device has no cState widget. The iPhone or iPad needs this version of cState too.

## Unreleased better battery estimate — 2026-12-24

- The battery estimate of an iPhone or iPad now learns from **up to 30 days** of readings. Before, it used two days. Newer days count more.
- It knows how much the device uses at each hour of the day, so a quiet night no longer counts like a busy evening.
- A new iPhone starts with Apple's battery figure for its model. Its own readings take over in the first days.
- The range after "between" now includes the steps of 5% in which iOS gives the battery to apps. After a week it comes from how far off the estimate really was.
- The 30 days stay on the device. Its report carries only the result: 24 numbers, one for each hour.
- The iPhone or iPad needs this version of cState too. Until then the Mac uses the last two days.

## Unreleased less power, processor and memory — 2026-12-23

- cState does much less work in the background. It looks for agents, chats and skills only where something changed.
- **This Mac**, **Power** and **Storage** draw only what changed. Numbers that change by themselves no longer roll.
- The 3D laptop and the moving lines stand still while another app is in front, and stop when you close the window.
- Ten minutes after you close the window, cState gives its memory back. It opens on the same page again. A window with an open form stays.
- A disk scan leaves the memory ten minutes after you last looked at it, unless you picked something in it.
- When it is quiet, cState asks iCloud for commands of your iPhone every 10 seconds, not every 3. After a command it asks every 3 seconds again.
- Start times of Codex sessions were sometimes wrong. They are right now.

## Unreleased alerts from scripts and servers — 2026-12-23

- The **Inbox** has a new part, **Alerts**. A script, a server or an agent sends them with one HTTP request. See [cstate.app/docs/alerts](https://cstate.app/docs/alerts/).
- **Acknowledge** stops an alert that repeats, for everybody. **Done** puts it away.
- This Mac shows a notification for a new alert while cState runs. Alarms ring on your iPhone.
- **Inbox → Notifications** sends a test alert and opens the page that makes the keys.

## Unreleased weak charger alert — 2026-12-23

- **Weak charger** is a new switch under **Devices → Alerts**. It is off until you turn it on.
- cState then notifies you when the battery of this Mac drains for 3 minutes while it is plugged in. The notification shows the battery level, what this Mac uses and what the charger can give.
- You get at most two of these an hour from one charger. A new charger counts as new.
- The 3D laptop on the **Power** page shows it too: the full cable turns orange, and orange dots come from the battery to help. A small bar shows how many watts come from each.

## Unreleased AI threats — 2026-12-23

- Security has a new **Threats** tab. It lists 26 threats, four of them for Macs and iPhones, and shows at most three things to do first.
- **Who can reach it** sorts your websites, open ports and devices into Everyone, Only you and Off. A click on one shows who gets in and lets you change it.
- Each threat opens a page with its steps: how long a step takes, what it stops, and which steps are done. cState marks a step done itself where it can check.
- You can add a device by hand, close sites for a break, create a decoy, and accept a risk for up to 180 days.
- A new server without data shows where to start in place of empty lists.
- **This Mac** shows if FileVault, the firewall, macOS updates and the screen lock are right on this Mac. **Open settings** opens the page where you change one. Only you see it: nothing of it leaves the Mac.
- The App Store version cannot read these four settings. It shows what each one should be and opens its page.
- The tab needs a Monitor server with the Threats part of Security.

## Unreleased notification channels — 2026-12-23

- The bell at the top right of the **Inbox** opens **Notifications**.
- cState on this Mac shows new pages and approvals as notifications while it runs. macOS asks for permission first.
- You can add Slack, Discord, Teams, Google Chat, Telegram, Mattermost, ntfy or a webhook: choose the service, paste the address, send a test. You can edit a channel, turn it off, test it and remove it.
- Your Monitor server keeps the channels and sends the alerts. It needs a version with notification channels.
- **Email** is a switch in the same place. It is off until you turn it on. Your account on cloud.cstate.app has the same switch.

## Unreleased cstate command, runner and Inbox — 2026-12-23

- The direct version brings the whole `cstate` command. **AI → Automation → Runner → Install** makes it available in Terminal. It needs Node.js 20 or later.
- **Set up…** in the same place makes this Mac a runner: it adds the runner to Monitor, writes the runner file with the repositories that you choose, and keeps the runner at work. You can stop it, add repositories and open the file there.
- After an update of cState the runner starts again with the new version, when no job is at work.
- The **Inbox** shows what Monitor found: monitors that are down, open incidents, responses that stopped, the most important findings, scans that failed, package updates that are ready, silent servers, an offline runner and devices with a low battery. Before, it showed only a number of findings.
- You can mark a finding as done in the Inbox with a right-click. It stays in Security until it is fixed.

## Unreleased Network page — 2026-12-23

- A click on the **Network** tile opens a new page. It shows which apps use the network, which companies are on the other side, and how much data moves.
- Drag over the speed line to see only that time. Click a spike to see which apps made it.
- Click an app or a company to see its connections in plain words, with the address, the state and the delay.
- **Open ports** lists the apps that others can connect to. An orange dot marks a developer tool that your whole network can reach.
- What an agent starts, such as `curl`, counts for that agent. The Power page now does the same.
- **Pause**, **Copy list** and **Forget Everything Now** are on the page. A right click on an app hides it.
- cState can keep daily totals of each app for 7 or 30 days. This is off until you turn it on.
- cState never sees what is in the traffic, and it forgets the list when you leave the page.
- The menu bar item **Network** is now **Monitoring**, because it is about your monitors. **Network…** under **This Mac** opens the new page.
- In the App Store version, connections shorter than three seconds often show without a company.

## Unreleased device alerts to Monitor — 2026-12-23

- **Send problems to Monitor** is a new switch under **Devices → Alerts**. It is off until you turn it on.
- Your Monitor server then hears when a phone has a low battery, the disk of this Mac is almost full, or this Mac is too hot. It hears again when the problem ends, and posts both to your chat channels.
- The switch needs a Monitor server that supports device alerts. The notifications on this Mac work as before.

## Unreleased right-click menus, prompts and tiles — 2026-12-23

- You can right-click almost everything: rows, cards and tiles in the main window, the sidebar and the Floating Panel. The menu has the actions of that item, such as open, copy, edit, share and delete.
- Notes are now prompts. Your saved notes move to Prompts with their text. They stay on this Mac until you press **Sync**.
- The Floating Panel has **Open all** and **New** side by side. You can write, edit and delete a prompt in the panel, and **Undo** brings a deleted one back.
- **Customize** shows the tiles of the Floating Panel. You can move, resize, add and remove CPU, memory, swap, storage, battery, network and cooling. Temperature and fans are one tile, **Cooling**.
- **Sleep the display** is now **Blackout display**, and its button is **Blackout**. It does the same: the screen turns off and this Mac keeps running.
- The temperature no longer drops to about 3 °C when a processor core sleeps.

## Unreleased chat settings — 2026-12-23

- The model list of a Claude chat shows every model that the Claude app offers, with the older ones in their own group. Before, it had four names.
- You can choose **Bypass permissions** for a Claude chat. It is locked, with the reason, when your organization or your Claude settings turn it off, when the Claude app does not allow it yet, and in a chat that was started from another device.
- A chat that already bypasses permissions in the Claude app shows that and keeps it. Before, cState showed and used **Accept edits**.
- Each effort has its own icon and color, and its name stays visible in a narrow panel. The folder name goes first.
- When you choose a model without your effort, cState takes the next lower effort. Before, it took the highest one.
- The lists of the chat, and the other pop-up menus in the window, follow the text size of cState.
- The lists work with the arrow keys, Home, End, Return and Escape, and you can type the first letters of a name.

## Unreleased iCloud switch and floating pill — 2026-12-23

- You can turn off **iCloud** for this Mac: **Devices → This Mac → Sync with your devices**. cState then removes the status, history and waiting commands of this Mac from your iCloud. Without a network it tries again later.
- That section now says what it does: it shows this Mac on your own devices. **Share with teammates** is a separate choice.
- The collapsed floating panel is a true circle at every text size. It is black and white, and its dot turns orange when something needs you.

## Unreleased This Mac cleanup — 2026-12-23

- **Insights** is gone as a page. The energy history is on the **Power** page, and the agent activity is on the **AI** page.
- The Storage and Power rows under the tiles of This Mac are gone. The tile and the battery line open those pages. A Mac without a battery has a power line too.
- The energy history now records watts on current Macs. Before, cState saved it without a number, so the chart stayed empty. It fills from this version on.
- **Cooling** is one card: temperature, fans, fan control and sensors. The temperature and the fan speed no longer need the cooling helper.
- **About this Mac** shows the chip, memory, processor, graphics, disk and running time.
- You can turn off the network and storage readings: right-click the tile, or open **Settings → Data**. cState then stops reading and drops what it has.

## Unreleased Full Disk Access fix — 2026-12-23

- cState now shows in the Full Disk Access list of System Settings on macOS 27, and Storage sees when you allow it. Before, it looked for a file that macOS 27 no longer has.

## Unreleased Browse safety — 2026-12-23

- Browse no longer shows the **Trending** list. Fake skills with malware took its first places on skills.sh.
- Browse installs skills from **official makers**. A skill of another maker must be **only text and stay offline**: no scripts, no links, no downloads. The page says why a skill does not pass.
- cState checks the files of such a skill at one commit and installs that commit. `npx skills update` does not change it later.
- These installs need the direct version of cState, Node.js 22.20 or later, and git. You can still read every skill and its audits.
- The skills in the kits of cState install as before.

## Unreleased agent chat — 2026-12-22

- The agent chat window has a new design: one reading column, your messages on the right, and a round send button that turns into stop.
- The chat now shows the **work**: commands, edits, reads, searches and tools. Work before an answer folds into one line, such as "Worked for 16m 21s". Click it to see each step.
- Each kind of step has its own icon and color. An edit opens its changed lines. A failed step says **Failed**.
- **Model**, **effort** and **what the agent may do** are menus under the message field. Your choice counts for the messages you send from cState to that chat, until you quit cState.
- When Claude or Codex has the chat open, that app decides these values, so cState only shows them.
- The folder is a menu too: show it in Finder, open it in Terminal or copy its path.
- When an agent asks a question with answers, the answers are buttons. A click writes the answer in the field, and you send it.
- Answers show headings, lists, tables, links and code with colors. You can select text across paragraphs.
- Return sends. Shift-Return or Option-Return makes a new line.
- Not verified: sending and stopping a real turn from the new window, and the App Store build.

## Unreleased page fixes — 2026-12-22

- The Team pages of Prompts and Skills that need an account or a paid workspace are now large and in the middle of the window.
- Labels of a prompt: a comma or Return makes a label. A click removes one, and Delete removes the last. Each label shows once. iPhone has the same field.
- The prompt form no longer lists skills and the "Write /name" hint at the bottom.
- Empty pages in AI and Prompts stand in the middle, with a picture. Before, some touched the left edge.
- The search and filters of the Board stay in view at every window width, also beside an open chat. The Prompts and Skills search goes under the tabs when there is no room.
- AI → **Automation** shows if agents keep this Mac awake, which agents run, and what happens when they finish: as usual, sleep or shut down.
- **Open insights** is no longer in AI. Insights, Power and Storage go back to the page you came from.
- One column now fills the width of the window. Three columns start in a smaller window than before.
- Settings → Appearance shows the pictures of the Dock icons again.
- Devices draws each battery with its real charge, with the number beside it. Green is charging, red is 20% or less, and grey is an old reading. This Mac uses the same drawing.
- The low battery notification is now a switch in its own **Alerts** group at the end of Devices. When macOS blocks notifications, a button opens System Settings.
- The 3D Mac has a small desktop that works: a menu bar, a Dock with the icons of this Mac, and windows for cState, Finder, Safari, Calendar, Terminal and the Trash. Click, drag, minimize and close them at any angle. The small **Keep awake** switch works the real one.
- Not verified: the pages for an account without a paid workspace, and the App Store build.

## Unreleased storage and agents — 2026-12-22

- This Mac has a new **Storage** page. cState measures every folder and draws the disk as the "c": its opening is the free room, and orange is what can go.
- Click a folder to go into it. **Up** (⌘↑) goes back, and **Go to…** shows a folder by its path. The map and the list use the same five colors, and light up together.
- **Can go** lists what an app or a tool makes again, such as build files, package downloads and caches. **Look first** lists what you must decide about, such as AI models, simulators and the Trash. Each one says how it comes back.
- Only things that come back by themselves can be deleted at once. Everything else goes to the Trash, and **Put back** undoes that. A last check refuses folders that a Mac or your work depends on.
- **Code** lists your git projects with their size, their last change and the number of earlier agent chats. **Ask** opens your agent there. It looks in those chats and in git, and asks you before it deletes.
- Settings → **Agents** ranks your agents and picks another one for a kind of work, such as large data or writing. Security, Storage and the new **Start an agent** in AI use it.
- This Mac has a back button, a small 3D picture of the Mac that follows the keep-awake switches, and rows for Storage, Power and Insights. Readings that a Mac does not give have no row.
- Agent logos have their own color: orange for Claude, blue for Codex, teal for Antigravity and purple for Gemini CLI. Logos that are black and white by design stay so.
- The email field of the sign-in sheet no longer shows its example address as a blue link.
- The Activity tiles no longer stay on "Reading this Mac…" after a change of page.
- Not verified: a scan with Full Disk Access, moving things to the Trash and back, and the App Store build.

## Unreleased skill safety — 2026-12-22

- Skills on this Mac, in the team library and on the server now show their **safety**.
- A skill with the same files as a public skill from `npx skills` shows the audits of skills.sh.
- Every skill gets a check of its files on this Mac. It looks for known patterns: code from the internet that runs at once, hidden text, files with keys, and orders to hide something from you. The page of the skill shows the file and the line.
- The check sends nothing. It does not prove that a skill is safe, so a clean result says **Nothing found**.
- A filter in This Mac shows only the skills to read first.

## Unreleased wide window — 2026-12-22

- A wide window now fills with content. Skills, Prompts, Incidents, Monitors, Inbox, On call, Devices and AI show their rows in two or three columns.
- Overview, Power and AI → Automation put their groups side by side.
- Pages for reading, such as one incident, one skill, Security and Settings, stand in the middle of the window. Insights is wider.

## Unreleased Keychain — 2026-12-22

- cState no longer opens the macOS dialog that asks for your **login keychain password**. When it has no access to the saved sign-in, you sign in again.

## Unreleased Browse skills — 2026-12-22

- The **skills.sh** tab of Skills is now **Browse**. It opens with the popular and trending skills, a shelf of makers with their pictures, and twelve subjects as colored tiles.
- A subject tile grows into the head of its own page. Its icon stands up under the pointer.
- Filters: safety, installs, installed or not, and official makers. Search results sort by best match or by installs.
- A maker has its own page. A search there finds only the skills of that maker.
- Each skill has a picture. Its page shows the description, the installs of the last weeks and the result of each audit.
- No result, no answer and too many filters each show a picture and a next step. No result also offers the subjects and the popular skills. Lists show their shape while they load.
- Skills that live on a website, such as open.feishu.cn, open the right page and give the right install command.
- Maker pictures come from GitHub. `PRIVACY.md` says so.
- A card with long labels, such as Design kit in Staff picks, stays in its column. Labels without room count in the "+2" at the end.

## Unreleased security responses — 2026-12-22

- The Security pane has new tabs: Responses, Updates, Servers, Surface, Tests and Setup. You can approve, deny, stop, retry or undo a response.
- **Let cState fix it** on a finding starts a runner. A code change comes as a pull request.
- Setup adds runners, rules and connections. Servers, Surface and Tests add a server, a domain, a supplier or a test. A token shows once.
- A `security.response` push opens its response.
- Verified: a debug build with preview data, and the new requests against a local MonitorBot. Not verified: `build.sh`, and the connection, domain and supplier forms by hand.

## Unreleased back button and swipe — 2026-12-22

- The back button is in the top bar on every page, next to the name of the page. It says where it goes, for example **Devices**.
- A two-finger swipe to the right goes back on every page with a back button: a device, Power, Insights, a skill maker, a skill of a kit and an open note. The arrow turns orange when letting go goes back. **Go → Back** (⌘[) works on these pages too.

## Unreleased cooling helper — 2026-12-22

- **This Mac** has a button to install the cooling helper, and one that opens System Settings when macOS waits for your approval. The menu says **Install Cooling Helper…** where it said Repair.
- The helper installs on a Mac that ever ran the App Store version. macOS refused it before, with "Operation not permitted". The helper now runs in the sandbox.
- A helper that waits for approval can be removed.
- The App Store version says that it cannot control the fans, and links to the help page.
- Cooling works while Macs Fan Control is open. A cState mode takes the fans over. If another app then changes them, cState stops and macOS controls them.
- Fewer cooling messages: no airflow alert, and no alert on top of the reason in **This Mac**.
- On the Power page each fan turns at its own measured speed. Without a fan reading they turn at a calm speed.

## Unreleased workspaces and icons — 2026-12-22

- The switcher at the bottom of the sidebar lists your **workspaces** and **Local**: this Mac and iCloud. Below them are the status pages of the open workspace. A new status page goes into the open workspace.
- **Sync** on This Mac and on a device has iCloud and each paid workspace. Both can be on at the same time.
- The battery of an iPhone or iPad shows **when it was last checked**. Click it for a graph: what the device sent, then an estimate of its battery now and in the next hours.
- **Share with teammates** shows a device to the people in a workspace. It is off until you turn it on for each device and workspace. They see its name, model, system, battery and temperature, and cannot control it.
- When you are signed in, your initials or your Gravatar picture show beside Settings. Gravatar is off until you turn it on.
- **This Mac** and the page of an iPhone or iPad use the width of a large window: two columns, or three on an ultrawide display.
- The app icon has glass layers, light and depth. The default is a black mark on orange, and all orange on black in dark mode. The other Dock icons use the same rendering.
- Prompt labels are chips, as on iPhone. The line that explained labels is gone.

## Unreleased iPhones and passkeys — 2026-12-22

- **Devices** shows your iPhones and iPads through your cState account or through iCloud. An empty list says what to do and has a QR code for the iPhone app.
- An iPhone has **Ring**, **Run shortcut** and **Refresh**. A disabled button says why. Refresh says when it is possible again.
- Shortcuts on the Mac has cState's actions: **Ring an iPhone**, **Send text or a link to an iPhone**, **Run a shortcut on an iPhone**, **Ask an iPhone for its status**, **Check status**, **Post an incident** and **Open cState**. The direct download had none before.
- An optional notification tells you when the battery of an iPhone is low.
- The direct download can link an iPhone to its Tailscale device, and shows if that device is online.
- Sign in with a **passkey**, and manage passkeys in the account settings.

## Unreleased chats and side panel — 2026-12-22

- A chat of Codex or the Claude app opens **beside the board** or the Inbox. In Sessions, a Codex chat opens the same way. It can fill the page or move to its own window.
- The chat shows its **messages** with their whole text, and a **summary**. **Summarize** asks the chat's own agent for a new one and counts toward its usage.
- You can **answer from cState**. A Codex chat always takes the message. A Claude chat takes it when the Claude app does not have the chat open. If it does, cState copies your message and opens the chat.
- The App Store version cannot start an agent. It shows the last messages it has, has no **Summarize**, and always copies your message and opens the chat.
- The **board** fills the window, has a search and puts chats that wait for you first. It remembers its grouping and its collapsed columns. The Workflow columns show when they are empty, and a chat can be dropped on them.
- **Open in Codex** opens the chat itself, not only the app.
- Posts, monitors, prompts, skills, skill kits and security findings open beside their page in place of a dialog. If another form would replace yours, cState asks first. Short forms such as a connection or a shift stay dialogs.
- The main window opens larger, at 1180 × 740.

## Unreleased one window — 2026-12-22

- The **Operator** and **Remote Inbox** windows are gone. The AI pane and the Inbox pane already did the same work.
- **Insights** is a page of This Mac. The Cooling section of This Mac shows the helper, what is wrong and what to do, and copies the cooling report.
- **Devices** lists the Macs of your private iCloud next to those of your account, each once. You can remove a Mac or old records there.
- **Settings** shows the agents cState sees now, under Automation. The switch for detection diagnostics did nothing and is gone.
- **Send File to iPhone…** replaces Share Result…. It is in the File menu and under This Mac in the menu bar. The file appears in the Inbox on the iPhone.
- An iPhone can read and open a shared chat on this Mac, now also a Codex chat. It can no longer move chats, change skills or change settings here. This Mac no longer sends its list of skills.
- The old monitoring screens that nothing opened are removed.

## Unreleased Floating Panel and motion — 2026-12-22

- New **Floating Panel**: a small window that stays over every app, Space and full-screen window. Open it from the menu bar menu or the Window menu. Its place and state are kept after a restart.
- The header has four buttons with tooltips: customize, open the cState window, collapse and close. A right-click opens the whole menu bar menu.
- **Prompts:** one line for each prompt, and one click copies it. Arrows or a two-finger swipe show the next page. A search shows when there is more than one page.
- **Notes** are a list under the prompts, or a tab of their own. A note opens in the panel with Back, Copy and Done. It can become a prompt, and a deleted note can be undone for eight seconds. Notes stay on this Mac.
- **Inbox** shows unread items that need you, all that need you, or all unread. The tab and the pill count these rows. Markdown marks no longer show in the question, here and in the main Inbox.
- **Mac** shows tiles for CPU, memory, swap, storage and battery, with temperature, fans and network as options. CPU and swap traffic are two-minute graphs. Memory and storage are rows of blocks, because they show how full something is. Rings and numbers are options.
- The battery is one line with the power that this Mac uses now, in watts. Dots run from the charger to the Mac, faster with more power.
- An orange dot on the Mac tab, the tile, the pill and the sidebar shows that this Mac needs attention: a busy CPU, high memory pressure, fast swap growth, a full disk, heat or a low battery. A line says what is wrong. **Seen** hides the dot until it gets worse.
- **Customize** changes the tabs and their order, prompts, Inbox, tiles, controls, alerts, pill, width, stay on top, snapping, fade and a global shortcut. The same options are in Settings, under Panel.
- It collapses to a pill. Click the pill to open it.
- Drag the panel by its header, an empty part or the pill. It snaps to the edges and corners of each screen, and a quick throw carries it there. Hold Command to place it freely.
- **Power** is a new page of This Mac. A click on the battery line opens it. A 3D laptop opens its lid, and a click on a part shows its numbers. Under it are the apps that use the processor, volts and amps as shapes, a cable to try at other volts, and a small circuit with two sliders.
- **Work the chip** keeps the fast cores busy for 10 seconds and shows what that costs. **Compare** marks the watts of now.
- The battery line shows the same live watts as the Power page. The "Estimated power" row, which only knew the battery current, is gone.
- The search for running agents uses far less CPU. It tests only new commands and reads the Codex session logs once.
- This Mac shows the same tiles. Memory no longer warns at 80% used, because macOS fills memory on purpose. Memory pressure decides now.
- Panes, tabs, rows, counts, meters and copy buttons now move for under 0.3 seconds. Nothing moves after a key press. Reduce Motion keeps only the fades.
- Empty panes line up with the rows that replace them, and those with a next step show a button. Skills opens on This Mac when there is no team.
- Shared parts are new for switch rows, control rows, icon swaps and loading lines. The prompt filters and the prompt editor use the shared menu and segments.

## Unreleased Inbox — 2026-12-22

- The Inbox has three views: **Needs you**, **Unread** and **All**, with a project filter. Pages, approvals and cover requests come first and show in every view.
- Agent chats are grouped as questions, problems, files and finished work. Each row shows the real question or problem and the logo of its app.
- Claude chats, skills and prompts show the Claude logo. Before, they showed the Claude Code robot.
- An item can be marked as read or done, or snoozed. The **…** menu does this for all shown items. A new turn in the chat brings it back. cState saves only ids and times, no text.
- A chat you opened in the Claude app after its last turn counts as read. Codex does not save this, so a Codex chat is read once you open it from cState.
- The sidebar badge counts unread items that need you. Finished chats do not count.
- **Show chats from** in the **…** menu turns Claude or Codex off for the Inbox.
- Right after launch the Inbox says it is reading your chats. It says **All clear** only when it knows.
- Codex chats stay on the board and in the Inbox while Codex is closed. Before, cState could not read them then.
- Request cover asks the teammate you choose. Before, the app sent the request to you. Only the teammate who was asked sees Accept.
- A page shows when it started. Before, it always showed the time of the last refresh.

## Unreleased menu speed and prompt text — 2026-12-22

- The menu bar menu opens at once. cState waited for macOS to report the status of its login item and helpers many times in each refresh, on the main thread. It now keeps the last status and checks for a new one in the background (`AppServiceStatus`).
- One refresh updates the menu once. A submenu is rebuilt only when its items change, so an open menu keeps its highlight.
- The Codex session logs are read off the main thread. The status for cState on iPhone is built only when it can be sent.
- A copied, shared or saved prompt has no empty lines at the start or the end.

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
