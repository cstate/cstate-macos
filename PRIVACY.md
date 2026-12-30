# cState Privacy Policy

**Last updated: December 24, 2026**

cState does not sell data. It collects no personal data unless you sign in to a cState account. The optional companion uses the user's private iCloud database for status, history, remote commands, and content the user chooses to share between their devices.

## Information used on your Mac

cState processes only the local information needed to provide its features:

- App preferences, such as keep-awake settings and timer choices, are stored locally in macOS user defaults.
- The direct-download version checks the local process list and Codex task markers to detect supported agent sessions.
- The Mac App Store version reads Codex task markers only after you select a `.codex` folder. Access is read-only and is stored as an app-scoped macOS security bookmark.
- When you open a chat, the direct-download version reads the messages of that chat from the files of Codex or Claude Code on this Mac. cState keeps them in memory only and does not send them to cState.
- When you send a message or choose **Summarize**, the direct-download version starts the `codex` or `claude` command on this Mac. The message, or the chat to summarize, then goes to the provider of that agent under your account with it. The agent works in the folder of the chat, with its permissions.
- The AI board reads the chat list of the Claude desktop app: titles, folders, pins, sections, times and the app's short turn summaries. It never changes these files. The direct-download version reads them in place. The Mac App Store version reads them only after you select the Claude folder.
- Version 2.2.0 can save estimated power readings and coarse agent activity intervals in a local SQLite database so the Power and AI pages can show history after a restart. Saving is enabled by default, can be paused on the **Power** and **AI** pages or in **Settings**, and can be deleted from each place. The database is bounded and does not contain prompts, output, file names, command lines, usernames, or serial numbers.

Local information is not sent to the developer, except what you choose to sync with a cState account. The optional companion shares the information described below through Apple’s private iCloud storage.

The Devices → This Mac disk readout uses the local volume's name, total capacity and available capacity. It does not scan file contents.

The Storage page starts a scan only when you click **Scan**. It reads the names, sizes and dates of files and folders, never what is in them. To count earlier agent chats for each code project, it reads the folder that each chat of Claude Code, Codex and OpenCode belongs to. The result stays in memory and goes away when you quit cState. When you choose **Ask**, cState starts your agent with a list of folder names, sizes and the places of those chats. The agent reads the chats and sends what it needs to its provider under your account with it.

This Mac shows how fast the Mac sends and receives data. cState counts the bytes of the network connections of the Mac. The tile does not see apps, companies or content, and it saves nothing.

The Network page also counts the bytes of each app and shows the companies on the other side. It reads this from macOS, and only while the page is open. A list inside cState gives the company for an address, so no address leaves this Mac. cState never sees what is in the traffic. It forgets the list when you leave the page. When you hide an app, cState saves the name of that app on this Mac until you show it again.

**Daily totals** are off until you turn them on. They keep the app, the day and two numbers on this Mac, for 7 or 30 days, and cState then counts while the page is closed too. They hold no company, address or site. When you turn them off, or turn off the network readings, cState deletes them.

**Show site names** is off until you turn it on. It exists only in the direct version, and only in copies that Apple allows to install the extension. You allow the extension in System Settings. It reads the site name at the start of each connection, keeps the names in memory for one hour, writes nothing down and stops no connection.

The Threats tab of Security shows if FileVault, the firewall, macOS updates and the screen lock are set well on this Mac. The direct version asks macOS for these settings while the tab is open. It keeps the answers in memory and sends them nowhere. The Mac App Store version does not read them.

You can turn off the network and storage readings. Right-click the **Network** or **Storage** tile, or open **Settings → Data**. cState then stops reading and drops what it has in memory.

This disk information is displayed locally and is not added to iCloud companion summaries. It is not sent to MonitorBot either, unless you turn on **Send problems to Monitor**. An alert about a full disk then has the free and total space. The app's privacy manifest declares disk-space display as its purpose.

## AI usage

The **Usage** page counts what your AI agents use. Counting is on by default. You can turn it off and delete the numbers on that page.

- cState reads the logs of Claude Code and Codex on this Mac. It keeps the number of tokens for each hour, with the chat, model, skill, MCP server and folder of the project. It keeps no prompts, answers or file contents. The titles of chats are read when the page shows them.
- The direct-download version starts your own `claude` and `codex` commands to read your limits, plan and credits. These commands ask their provider under your account. cState never reads your sign-in to Claude or Codex. The Mac App Store version starts no commands and shows only the limits that the Codex logs hold.
- The numbers, the date you add for credits and the work you plan stay on this Mac. When planned work starts, its text goes to the agent that you chose.
- When you use the companion, the status of the Mac also has your limits, credits, next resets and the cost of today and of 7 days. It has the names of projects only if you share agent chats with project names. With a cState account, this status passes through cState Cloud. Your teammates never see it.
- Messages such as **All agents finished** are off until you turn them on. With **iPhone** on, the title and text of a message go to your iPhone through cState Cloud, or through your private iCloud without an account. They can name a chat.

## Data collection and tracking

cState has:

- no analytics or telemetry;
- no advertising or tracking;
- no required account;
- no developer-operated server that you must use; and
- no bundled third-party SDKs.

When you use the companion, the Mac publishes status (including CPU and memory use, battery, and current agent activity), bounded daily energy and agent-hour summaries, and recent five-minute energy buckets. It reads short-lived, named commands from your private iCloud database. A stable machine identifier distinguishes your Macs and prevents duplicate listings after reinstalling. The apps encrypt all of this end to end before it goes to iCloud. The key is in your iCloud Keychain. Apple and the developer cannot read the content; Apple sees record names, device identifiers, sizes and times.

Live Activities can display your chosen Mac name, usage readings, session timer, and agent counts on the iPhone Lock Screen and Dynamic Island. They contain no prompts or chat content. Configuration is stored locally on the iPhone, and you can stop monitoring from Live Activity in the app.

Sharing agent chats is off by default. If you turn it on in the Inbox on iPhone or in Settings on the Mac, chat titles, project and folder names, chat states, the text of open questions and your answers go to your other devices. They can contain code and private text. They travel through your private iCloud, or through cState Cloud if you sync with a cState account. cState Cloud stores them encrypted and can technically read them. Opening a chat requests bounded message excerpts from your Mac. Full filesystem paths and source identifiers are not included in this projection. You can disable sharing on either device; this stops further content requests and clears the companion’s in-memory content when it receives the updated state. Previously sent command records are deleted after about one day on cState Cloud. In your private iCloud they remain subject to its command retention period.

Files, text, and context you explicitly send between your devices also travel through your private iCloud database, with the same end-to-end encryption. These transfers are separate from the sharing of agent chats. Content you export, copy, or share using the system share sheet goes to the destination you choose.

When local history saving is disabled, the companion history payload is empty. Local preferences, history, and folder-access bookmarks remain on your Mac until you change them, delete them, reset the app, or remove the app’s data.

## Your devices and the cState account

Signing in to a cState account is optional. When you sign in, your iPhone or iPad sends a short status to cState Cloud, so your other devices can show it: name, model, system and app version, battery now and in the last two days, how much battery it uses at each hour of the day (from up to 30 days of readings that stay on it), network type, temperature state, whether notifications and alarms are allowed, what started the report, whether a cState widget, the shortcut and Background App Refresh are set up, and the names of shortcuts you list. It sends no location, no IP address of your network, no contacts and no list of apps. The status of your Macs, their history summaries and the content of a Live Activity also pass through cState Cloud, so they work without iCloud. cState can technically read this data. It uses the data only to show and update your devices. You choose the workspaces that a device syncs through. Only you see your devices, unless you turn on **Share with teammates** for a device in a workspace. It is off by default. The members of that workspace then see the name, model, system, battery, temperature state and time of the last report of that device, and your name. They cannot control it, and they do not see its agents, chats, shortcuts, network or battery history. When you turn it off, cState Cloud deletes that shared status. Without a paid workspace, or with every workspace off, cState Cloud keeps no status of the device.

Your initials show as your picture. If you turn on **Show my Gravatar picture**, cState Cloud sends a hash of your email address to Gravatar and passes the picture on. Gravatar does not see your devices.

You can hide an iPhone in the app on that iPhone. That removes its record from cState Cloud and from your private iCloud. Signing out removes it from cState Cloud. Without an account, the status goes only through your private iCloud database. Files between your devices always go through your private iCloud.

Passkeys are kept by Apple Passwords or your password manager. cState Cloud stores only the public key.

The direct download can also read the list of your devices from Tailscale on this Mac. It does so only after you choose **Find** in the Tailscale row of an iPhone. The list stays on this Mac.

## Public skills

**Browse** in Skills reads the public catalogue on skills.sh. Your search words, the names of the skills in the list and the skills you open go to skills.sh. The pictures of makers come from GitHub, which receives the account name of each maker. Both services see your IP address. cState sends no account or device information with these requests. Nothing is sent until you open Browse, a kit, a public skill or the list of your skills.

The list of your skills asks skills.sh for the audits of the skills that `npx skills` installed from GitHub or a website. It sends their names and their source, such as `owner/repository`. If you installed a skill from a private repository, that name is sent too. A skill that you changed, wrote or copied by hand is never sent. cState checks the files of every skill on this Mac, and that check sends nothing.

## Device alerts to your Monitor server

The Mac app can send device problems to your own cState Monitor server. This is off by default. The switch is **Send problems to Monitor**, under **Devices → Alerts**. When it is on, this Mac sends an alert when a problem starts and another when it ends: an iPhone or iPad has a low battery, the disk of this Mac is almost full, or this Mac is too hot. While the switch is on, cState reads the disk space and the heat state of this Mac every minute.

An alert has the name of the device, an ID that keeps two devices with the same name apart, the problem and its value, such as 18% or 95 °C. It goes straight from this device to the server that you chose, not through cState Cloud. The server posts it to the chat channels and webhooks that you set up there, such as Slack or Discord. Their own privacy policies apply. When you turn the switch off, nothing more is sent.

## Direct connections to your own computers

Your devices can connect to your own Macs and servers without cState Cloud. The traffic is encrypted from one end to the other. If a direct path is not possible, a public relay of the iroh project (Number Zero, Inc.) passes the encrypted traffic on. The relay and its address lookup see IP addresses, device keys, times and amounts of data. They cannot read the content. Two devices that connect directly see each other's IP address. Monitors and their results stay on your computers. With a cState account, cState Cloud stores the name, the kind and the public key of each device that connects this way. With a paid workspace, a relay of cState can pass the traffic on in place of the public one. It sees the same things and cannot read the content either. It asks cState Cloud whether the device may use it, and keeps no list of connections.

## Control from your iPhone

Your own iPhone or iPad can control this Mac over the same direct connection. Everything is off until you turn it on for a device in **Settings → Remote control** and confirm with Touch ID or your password. A teammate never gets this. It exists only in the direct-download version.

- **Shortcuts and apps** run your shortcuts, open or quit apps, change the volume, and read or write the clipboard when you ask for it on the phone. The list of your shortcuts and apps goes to that phone. cState does not send a clipboard that a password manager marked as private.
- **Terminal** and **Local sites** give the phone the same access that you have on this Mac. cState holds the text of an open terminal in memory, so that you can come back to it. It writes no command and no output to disk.
- **Screen** and **Control** use a separate program, cState Remote. macOS asks you to allow screen recording for cState, and the pointer and the keyboard for cState Remote. The pictures go to your phone, encrypted, and are not saved. While a phone looks, this Mac shows it.
- **Unlock from the phone** is off until you turn it on. The phone sends the password you type. cState uses it once and does not keep it.
- The phone confirms with Face ID or its passcode. The key for that stays in the secure chip of the phone.

This Mac keeps a list for 90 days: which device, which kind of session, when it began and ended, and whether it was direct. The list has no content and stays on this Mac.

## Alerts from scripts and servers

You can let your own scripts, servers and agents send alerts to your cState inbox. cState Cloud stores the title, text and link of an alert encrypted, and deletes the alert 30 days after its last update. cState can technically read this data. It uses the data only to deliver the alert to you and the members of the workspace it was sent to. Apple's push service carries the notification to your devices. An alert that you send to your own cState Monitor server without cState Cloud stays on that server and in this app. Do not put passwords in an alert.

## External links

The **Support & Creator** menu can open the Uncascade website, YouTube, the public bug tracker, and Uncascade contact support in your default browser. cState does not receive information about your activity on those services. Their own privacy policies apply after you leave the app.

## Children’s privacy

cState does not knowingly collect information from anyone, including children.

## Changes to this policy

If cState’s privacy practices change, this file will be updated and the revision date above will change. The [Privacy Policy](https://cstate.app/privacy/) covers all of cState, with your rights and how long data is kept.

## Contact

MB Uncascade, V. Nagevičiaus g. 3, LT-08237 Vilnius, Lithuania. Email [hello@cstate.app](mailto:hello@cstate.app).
