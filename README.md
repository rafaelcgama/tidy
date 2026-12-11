# Tidy

Tidy keeps your Mac clean, safe and fast. It finds the junk that's hard to find by hand: what removed apps and old installers leave behind, caches and logs nothing uses anymore, and background helpers nobody needs. It removes apps completely, checks for malware and for anything suspicious that starts on its own, and shows how busy your Mac is. Items moved to Quarantine can be put back for 30 days.

Tidy is a native Mac app for macOS 13 Ventura or later, on Apple silicon and Intel.

## Recent updates

### 1.2.0

- **Drag an app onto the Uninstaller** from Finder, as in AppCleaner. The Uninstaller no longer lists every file: pick or drag an app, click **Remove…**, confirm, and the app and everything it put on your Mac go to Quarantine. **Cancel** clears the screen again. Other apps that came with the same installer are left alone. An app in your Downloads folder is refused, because Tidy never opens that folder.
- **App containers:** the Uninstaller also cleans the private storage ("containers") of an app's extensions, such as a Safari extension's. macOS may ask once whether Tidy can access data from other apps; click Allow.
- **Homebrew apps:** when you remove an app Homebrew installed, Tidy then lets Homebrew know, so Homebrew stops listing and updating it. The app still goes to Quarantine; Homebrew's own step can't be undone, and the review says so.
- **Applications, Widgets and Plugins**, as in AppCleaner: a menu above the Uninstaller's list switches between your apps (split into **User Applications** and **System Applications**), old Dashboard widgets, and plug-ins: settings panes such as MySQL's, screen savers, Quick Look and Spotlight add-ons, browser and audio plug-ins. Removing a plug-in also takes what its installer put on the Mac; for MySQL, that's the database program and its startup item too.
- The line between the list and the right side can be dragged both ways, and Tidy remembers where you leave it. The list starts wider.

### 1.1.1

- **Empty Trash…** no longer shows an error when the Trash is already empty; the Trash card just says so.
- It waits up to 10 minutes for a big Trash and, if Finder can't empty it, says why instead of always pointing at the permission.

### 1.1.0

- Compact **Eject All** and **Mark Junk Read** buttons side by side in the menu bar. Mark Junk and Trash as read without running a scan.
- **Smart Care** includes supported temporary-data cleanup in its normal scan and single cleanup confirmation, with technical details tucked away. Homebrew dependencies it no longer needs are included in the same cleanup.
- More npm, pip and Yarn cache locations, including supported configured locations, while keeping tool-managed stores out of ordinary cleanup.
- Stronger installer verification and recoverable app replacement, bounded HTTPS update checks, and the security-fixed YARA 4.6.0 engine.
- Tidy never opens your Downloads folder: Smart Care and Quick Scan no longer look there, and a malware scan skips it even if you choose it.
- Tidy runs only as Tidy.app, so macOS lists it once, as **Tidy** with its icon.

### Earlier releases

The latest feature PRs, merged on December 9, 2026, add:

- [**Smart Care, Uninstaller and Homebrew improvements (#3)**](https://github.com/rafaelcgama/tidy/pull/3): empty Finder's Trash after confirmation, clearer cache selection guidance, a refresh button for the app list, and Homebrew cask and formula updates with **Update All**, pinned-package handling and clearer errors. Mail actions explicitly target macOS's built-in Mail app.
- [**Eject All External Drives (#4)**](https://github.com/rafaelcgama/tidy/pull/4): safely eject external storage from the menu bar panel, with startup-drive protection, feedback for busy drives and feedback after successful ejection.

## Install

1. Download [**Tidy.dmg**](https://github.com/rafaelcgama/tidy/releases/latest/download/Tidy.dmg) from the latest [release](https://github.com/rafaelcgama/tidy/releases).
2. Open it and drag **Tidy** onto **Applications**. Then eject the Tidy disk (⏏ next to it in Finder's sidebar).
3. Open Tidy from Applications.

The first time you open it, macOS says it can't check Tidy for malware, because Tidy isn't signed with a paid Apple Developer ID. Click **Done**, open **System Settings › Privacy & Security**, scroll down, click **Open Anyway** next to the message about Tidy, and confirm with your password. You only do this once.

To download and open the same disk image from Terminal:

```sh
curl -fL -o ~/Downloads/Tidy.dmg https://github.com/rafaelcgama/tidy/releases/latest/download/Tidy.dmg && open ~/Downloads/Tidy.dmg
```

### Update

Tidy checks for a new version when it starts, and Smart Care and the menu bar panel say when one is out. To check now, choose **Tidy › Check for Updates…** while Tidy's window is open, or **Check for Updates…** from the ⚙ menu in the menu bar panel. The Software Update window shows what's new. **Install Update** downloads the new Tidy, checks the installer size and SHA-256 digest against its GitHub release, checks the app's identity and code signature, replaces the old one and opens it again. Developer ID–signed copies also require the update to be signed by the same team. A failed replacement restores the previous app when possible. Nothing is installed until you click, and your settings and Quarantine are kept.

Updates are detected by build number, so a newer build can appear even when its public version is the same. In that case, the update window shows both build numbers to tell them apart.

### Uninstall

1. In Quarantine, put back anything you want to keep.
2. If you installed the admin helper, remove it in **Settings › Admin Helper**.
3. Quit Tidy and drag it from Applications to the Trash.
4. To remove its data too, delete `~/Library/Application Support/Tidy` and, if it exists, `/Library/Application Support/Tidy`.

## How Tidy works

- **You see everything first.** Items moving to Quarantine are listed with their sizes before anything moves. Smart Care includes unused temporary data in the same cleanup confirmation; its size may be unavailable in advance. Technical details are optional. For Finder's Trash, use **Open Trash** to review its contents before confirming **Empty Trash…**.
- **Quarantine cleanup can be undone.** Ordinary cleanup, app removal and malware quarantine move items to Quarantine for 30 days, where you can put them back. They are deleted for good after that, or when you delete them from Quarantine yourself. **Empty Trash…** is separate: it asks Finder to permanently delete the Trash after confirmation, without a Quarantine copy. The additional temporary-data cleanup also deletes through the package manager, without a Quarantine copy; the same confirmation explains which part cannot be undone.
- **You decide when.** Tidy never scans, cleans or updates on its own, and it never shows notifications. At most it tells you, inside Tidy, that a scan is due or that a new version is out.
- **Speed comes first.** Caches that keep your apps fast stay: only caches nothing has used for 30 days are selected.
- **Safe places only.** Tidy looks only in known junk locations. It never touches `/System`, files macOS protects, Keychains, Mail's files or the Photos library, and it works without Full Disk Access.
- **Your files are yours.** Tidy doesn't hunt for big or duplicate files. Tidy never opens your Downloads folder, not even for a malware scan or an update. You can choose another personal folder for a malware scan.

macOS may ask for permissions while you use Tidy.

- **Your administrator password**, when Tidy removes something that belongs to the whole Mac, such as system caches or an app's helper in `/Library`. The optional admin helper does that without asking (see Settings).
- **Whether Tidy may control Finder**, the first time you click **Open Trash** or **Empty Trash…**, so that Finder opens or empties the whole Trash, as the Dock does. If you don't allow it, **Open Trash** falls back to your Trash folder, which shows only what you deleted on this Mac, not in iCloud Drive or on other disks. Emptying the Trash needs Finder permission under **System Settings › Privacy & Security › Automation**.
- **Whether Tidy may control Mail**, the first time you click **Mark Junk and Trash as Read** in Smart Care or **Mark Junk Read** in the menu bar. This action does not require Documents access or control of System Events. If macOS blocks it, Tidy reports the failure without adding settings buttons.

macOS may ask for Finder or Mail access again after an ad hoc signed build is updated or rebuilt.

Tidy runs from **Tidy.app** and appears as **Tidy** with its icon in macOS. Older **TidyApp** entries in Privacy & Security › Automation are saved records from earlier builds.

## The tabs

Each of the six tabs in the sidebar does one job.

### Smart Care

One scan for junk, login items and browser settings. The report shows:

- **Cleanup:** how much junk is selected for you, plus any supported temporary data whose size is not known in advance. **Clean…** opens one confirmation. Click the Cleanup box to review and select files. If Tidy cannot be sure about an app leftover, it stays unselected.
- **Trash:** **Open Trash** opens Finder's Trash, the same one the Dock opens. **Empty Trash…** asks for confirmation, then has Finder permanently delete its contents, including items on other mounted volumes. This cannot be undone through Quarantine. If Finder cannot empty it, Tidy says why (no permission, an item in use, or Finder still busy with a big Trash) and offers **Open Trash**. macOS keeps the Trash private from apps without Full Disk Access.
- **Junk and Trash Mail:** **Mark Junk and Trash as Read** has macOS's built-in Mail app mark the unread messages in its Junk and Trash as read, in all your accounts, and says how many. Mail does the marking, so they show as read on your other devices too, and Tidy never opens Mail's files. If Mail isn't open, it opens.
- **Protection:** "Nothing suspicious", or how many findings there are, with **Open Protection**.

The cleanup list opened from the Cleanup box works like Quarantine's. Tick items one by one or a whole kind at once, or use **Select All**. **Clean…** confirms the selection, including any temporary-data cleanup, before anything changes. Right-click a file to reveal it in Finder, and **Report** goes back to the report.

The file list shows how much is selected and marks unchecked groups as **Not selected**. Warnings explain which items may still be useful. User caches are temporary data apps can rebuild; recently changed caches start unchecked.

After cleaning, Smart Care shows what moved to Quarantine and whether temporary-data cleanup completed or left anything behind. **Undo** restores only Quarantine items. Its start screen shows when you last scanned, a reminder when a scan is due, and a new version of Tidy when there is one.

The scan looks for what takes up space without doing anything useful, grouped by kind:

- **Your apps' caches and logs**
- **Package manager caches:** Homebrew, npm, Yarn, pip, Cargo, Go, Gradle, CocoaPods, Conda. Supported uv and pnpm stores are maintained by Smart Care using the tools' own pruning commands.
- **Xcode leftovers:** DerivedData, archives, iOS device support files, simulators and their caches
- **Old macOS installers:** the "Install macOS" apps
- **Leftovers of removed apps:** what deleted apps left in your Library and in `/Library` for all users: settings, saved data, window state, web caches, cookies, startup items and the helpers they run, and folders named after the app's maker once none of its apps is left (a "VMware" folder, say)
- **System caches, logs and crash reports**, which need your administrator password

What's selected for you is what's safe to remove:

- caches, Xcode build files and simulator caches nothing has used for 30 days, and your apps' logs
- simulators Xcode can no longer run
- macOS installers for the version you run or an older one, since Apple lets you download them again
- of removed apps' leftovers, only what can't matter: startup items whose program is gone (they start nothing), window state, web caches, cookies and recent-documents lists

System caches, logs and crash reports are listed but never selected for you, because removing them needs your administrator password; tick them yourself if you want them gone. Recent entries, saved archives and uncertain leftovers stay unchecked with warnings. Protected macOS files remain excluded.

An app counts as installed wherever it is: in Applications, in your own Applications folder, or anywhere else Spotlight has indexed its bundle ID. Tidy reads embedded helper IDs in standard application folders. Files an app maker's apps share, such as updaters, stay while any app from that maker is installed. What Tidy can't be sure about is listed but not selected, because an app kept somewhere Tidy can't see looks removed. Removed apps' containers are left alone, because macOS asks before an app looks inside another app's container.

#### Temporary files

Smart Care checks installed tools during its normal scan and includes supported temporary-data cleanup in the same result. There is no separate developer screen or tool-by-tool workflow. Choose **Clean…** from the report, then confirm once. Click the Cleanup box for optional file selection. **Unused files and dependencies** can be included or excluded as a single group in the cleanup list alongside caches, logs and app leftovers. No cleanup runs during scanning.

Ordinary files move to Quarantine. Additional temporary data is cleared permanently by Homebrew, uv or pnpm, including Homebrew dependencies it no longer needs, and the confirmation clearly says that this part cannot be undone. uv and pnpm do not provide an itemized preview or a reliable reclaimable-size estimate. The displayed file total excludes that unknown amount. Apps may need to download or rebuild removed cache data later. Homebrew autoremove is included only for dependencies Homebrew reports are no longer needed by its installed packages. It does not uninstall explicitly requested packages.

Tidy rechecks each plan immediately before cleaning; changed or expired plans are skipped, and failures remain visible in the result. Undo restores only Quarantine items. Tidy's own Homebrew updater and cleanup cannot run Homebrew concurrently.

Smart Care also asks installed tools for configured cache locations. Homebrew, npm, pip and Yarn locations are accepted only inside dedicated cache folders under your home directory: `~/Library/Caches`, `~/.cache`, `~/.npm` and `~/.yarn`. Symlinks into projects or personal-data folders are skipped. Native stores and Homebrew caches handled by the tool are excluded from ordinary Quarantine cleanup to prevent overlapping actions.

### Uninstaller

Removes an app together with everything it put on your Mac:

- its settings, caches, saved data and containers in your Library, including the containers of its extensions (macOS may ask once whether Tidy can access data from other apps)
- its logs and crash reports
- the login items, background helpers and startup items it installed
- its files in `/Library` for all users
- for apps installed with a .pkg, everything that package installed. Files other apps share are kept.

A menu above the list, as in AppCleaner, switches between **Applications** (your own Applications folder under **User Applications**, the shared one under **System Applications**), **Widgets** (old Dashboard widgets; today's widgets live inside their apps and go with them) and **Plugins**: settings panes, screen savers, Quick Look and Spotlight add-ons, browser plug-ins and audio plug-ins and devices, from your Library and `/Library`. Removing a plug-in works like removing an app. It takes the plug-in, its settings and what its installer package put on the Mac, including the other packages that came in the same installer from the same maker. For MySQL's settings pane, that's the database program in `/usr/local` and its startup item. When that installer also put an app on the Mac, only the plug-in's own package counts, because the app may need the rest. Plug-ins are matched by their id only, never by name. The line between the list and the right side can be dragged both ways, and Tidy remembers where you leave it.

The list includes iPhone and iPad apps installed on the Mac, and it updates as soon as an app is added to or removed from Applications. The refresh button at the top of the list reloads it on demand and shows progress while it works. It keeps your selected app if that app is still installed. Sort the list by **Last Opened** to find apps you no longer use. Pick an app, or drag one onto the Uninstaller from Finder (an app in your Downloads folder is refused before Tidy reads anything of it). Tidy shows the app with its total size and one **Remove…** button. There's no list of files to go through: removing an app takes everything it put on your Mac, except other apps that came with the same installer. After you confirm, it all goes to Quarantine. **Cancel**, or Esc, clears the screen again. A running app has to be quit first (**Quit App**). Background helpers are stopped before they're removed, and started again if you undo.

**Apps installed with Homebrew.** Tidy asks Homebrew which apps it installed (when the Uninstaller loads its list and again when the apps change, so it rarely gets in the way of your Homebrew updates). For those apps the Uninstaller shows **Installed with Homebrew**. Removing one moves the app and its files to Quarantine as usual, and then runs `brew uninstall --cask --force <name>` so Homebrew stops listing and updating it. The review says plainly that this Homebrew step can't be undone: Homebrew forgets the app and may delete files of its own, and an app put back from Quarantine is no longer updated by Homebrew. If Homebrew can't finish (for example, because it needs your password), the result shows the command to run in Terminal. Tidy doesn't use Homebrew's `--zap`, because its own leftover search covers those files and keeps them undoable.

Smart Care finds what apps you deleted long ago left behind. It still leaves those apps' containers alone, so a scan never brings up a macOS prompt.

### Updater

**Check for Updates** finds newer versions of your apps and Homebrew packages. **Apps** and **Homebrew** each show an update count and can be collapsed; Tidy remembers which sections you leave open.

- **Apps that update themselves (Sparkle):** **Release Notes** shows what's new, and **Open App to Update** opens the app so its own updater installs it. Only HTTPS feeds are checked; betas and versions that need a newer macOS are skipped. Checks run at most four at once, with bounded feed sizes.
- **Homebrew packages:** separate **Casks** (applications and SDKs) and **Formulae** (tools and libraries) groups show installed and available versions. **Update** installs one package's update; **Update All** updates all listed packages that are not pinned. Packages pinned in Homebrew are marked **Pinned** and kept at their current version. The check includes casks that update themselves, too.

Tidy asks Homebrew for the list again after an update or batch of updates and reports failures or packages that still need updating. If a Homebrew check fails, it shows the error and keeps the last successful list, when available, instead of claiming everything is up to date. Checking and Homebrew update buttons are disabled while Homebrew updates run.

App Store apps are left to the App Store, and nothing is installed unless you click. Tidy updates itself (see [Update](#update)). The command-line tool's `tidy updates` command lists Sparkle apps and Homebrew casks; formula updates and **Update All** are available in the app.

### Protection

Everything that could harm your Mac or watch you, on one screen.

**Malware** checks your files against Apple's own malware list: the XProtect rules macOS uses, which Apple keeps up to date. Tidy reads them from your Mac and runs them with the YARA engine.

- **Quick Scan:** your apps, what starts at login or boot, and the shared and temporary folders
- **Scan Folders or Files…:** only what you choose

Each threat shows where it is and what it matched. Tick threats or use **Select All** in the bar under the list: **Quarantine Selected…** and **Quarantine All…** move them where they can't run, and you can put them back if it was a mistake. Apple's list is mentioned only if something is wrong with it. Files over 128 MB and files stored only in iCloud aren't read.

For advanced use, put your own YARA rules (`.yar`, `.yara`) and lists of known-bad SHA-256 hashes (`.txt`, `.csv`, `.tsv`, `.sha256`) in `~/Library/Application Support/Tidy/Signatures`. A file that can't be used is named on the screen. To test the scan safely, use the standard EICAR test file, which Tidy recognizes.

**Startup items and browser settings** are checked each time you open Protection, and **Check Again** checks once more. Tidy looks at what starts on its own (launch agents and daemons) and at your browsers' settings, and flags, with the reason:

- programs not signed by a developer Apple knows, or changed after they were signed
- programs that run from hidden, temporary or shared folders
- scripts that download or decode code
- browser settings forced by a profile, such as a locked search engine or extensions installed by policy, a common adware trick

For each finding, **Reveal in Finder** shows it and **Move to Quarantine…** stops it from starting (you can undo that for 30 days). macOS's own items are never touched. Startup items whose program is gone start nothing, so Smart Care lists them with the junk instead.

Below them are two lists of who can watch you, each with an **Open** button:

- **Apps that can watch you or control your Mac:** the System Settings pages for Camera, Microphone, Screen Recording, Input Monitoring and Accessibility, where you see which apps have access and can turn it off
- **Websites that can watch you:** the page in Chrome, Firefox, Edge and Brave, when they're installed, that lists the sites allowed to use your camera, microphone, location, notifications and more

### Performance

Live numbers from macOS:

- **CPU:** how much is in use, out of how many cores. Click it to open Activity Monitor.
- **RAM:** how much is in use, out of your total, counted the way Activity Monitor counts it (16 GB shows as 16 GB). The bar turns orange or red when RAM runs short. Click it to open Activity Monitor's Memory tab.
- **Hard Drive:** how much space is free on your Mac's hard drive. Click it to open your home folder in Finder.

When RAM or hard drive space runs low, a tip says what to do. **What starts with your Mac** explains the three lists macOS keeps of things that start by themselves (Open at Login, Background Activity and Extensions), and **Open System Settings…** opens the page where you turn them off. Tidy has no switches of its own for these, so it never disagrees with macOS. **Show in Menu Bar**, at the top right, turns the menu bar monitor on or off.

### Quarantine

Items Tidy moved to Quarantine in the last 30 days, one entry per clean, with how many items and how much space:

- **Put Back Selected** returns the ticked entries to where they came from. It never overwrites a file that has reappeared since.
- **Delete Selected…** and **Delete All…** delete for good, after a confirmation that lists every item and its size.
- Right-click an entry and choose **Show in Finder** to see its files.

Entries older than 30 days are deleted for good the next time Tidy starts.

## Menus, menu bar and settings

### Menu bar

Tidy lives in the menu bar, like other menu bar apps: it shows CPU and RAM use there. Click it to see CPU, RAM and Hard Drive with a bar each, any reminder that's due, a new version of Tidy when there is one, **Open Tidy**, **Quit Tidy** and a ⚙ menu with:

- **Settings…** (see below)
- **Check for Updates…** (see [Update](#update))
- **Tidy Help**, which opens this guide
- **About Tidy:** the version and build you have, links to this guide and the release notes, and the licenses of the code Tidy includes

**Eject All** requests normal ejection for mounted external drives and cards, user-mounted disk images and network shares. Tidy checks the mount list again and names anything still mounted or busy. It checks device metadata without browsing files on external drives. The button acts on storage and requires no Finder or Accessibility permission. For an iPad or iPhone syncing with Finder, finish the sync or backup and use Finder’s ⏏ before unplugging.

Beside it, **Mark Junk Read** marks unread messages in macOS Mail's Junk and Trash as read across all accounts. It opens Mail if needed and requires no Smart Care scan. Each button shows progress independently; results and permission errors appear below the row. Incomplete Mail actions report the successful count and failed mailbox checks instead of claiming every account was updated. The Mail action is shared with Smart Care so the two places cannot start competing requests.

While Tidy's window is open, Tidy is also in the Dock and has its menus at the top of the screen, like any app. Closing the window takes it out of the Dock and keeps it running in the menu bar, and when Tidy opens at login it starts there, with no window.

### Menus

While Tidy's window is open, the **Tidy** menu has **About Tidy**, **Check for Updates…** and **Settings…**, and **Help › Tidy Help** opens this guide. With the menu bar monitor turned off (**Settings › General**), Tidy is an ordinary app: it's in the Dock while it runs, and closing its window quits it.

### Settings

- **Reminders:** off until you turn them on. Tidy reminds you when your last Smart Care scan or malware Quick Scan is older than one week, two weeks, a month or three months. Reminders show only in Smart Care and the menu bar panel, never as notifications.
- **General:** show CPU and RAM in the menu bar (turned off, Tidy is an ordinary app in the Dock), and open Tidy at login.
- **Admin Helper:** optional. Without it, macOS asks for your password each time Tidy needs administrator rights. With it, a small helper does that work without asking, staying within a short list of system folders. It needs a Tidy signed with an Apple Developer ID (see [Build the .dmg yourself](#build-the-dmg-yourself)), so with the normal download macOS asks for your password instead.

### Where Tidy keeps things

- **Quarantine:** `~/Library/Application Support/Tidy/Quarantine`, one folder per clean, each with a `manifest.json` of what came from where. `history.jsonl` in the same folder logs every move, put-back and deletion.
- **What needed administrator rights:** `/Library/Application Support/Tidy/Quarantine`
- **Your own malware rules:** `~/Library/Application Support/Tidy/Signatures`

## Security scope

Tidy's cleanup and checks are tools you run explicitly. They do not guarantee that your Mac is free of malware or immune to exploits.

- The optional administrator helper accepts only the Tidy application signed by the same Apple developer team and limits filesystem operations to its allowlist. Without it, macOS asks for an administrator password when required.
- Self-updates require HTTPS metadata and installer URLs from this repository, the published installer size and SHA-256 digest, and a valid matching app bundle and build. Signed copies also enforce the same signing team. Update checks do not keep a disk cache or cookies.
- The standard download is signed ad hoc, so it has no Apple-certified publisher identity or notarization. Its updater still relies on the security of the GitHub repository and release account. A Developer ID–signed and notarized build gives stronger publisher verification.
- The bundled YARA engine and its upstream commit are documented in `Sources/CYara/NOTICE.md`. Tools are launched from trusted local paths without shell interpolation, and code-loading environment overrides are removed from package-tool invocations.

## Working on Tidy

### Requirements

- macOS 13 Ventura or later
- Xcode, free on the App Store. With only the Command Line Tools, Tidy builds for your Mac's processor only.

### Run from source

```sh
git clone https://github.com/rafaelcgama/tidy.git
cd tidy
NO_OPEN=1 scripts/make-app.sh
```

Quit Tidy before replacing it. Install `build/Tidy.app` in Applications and open **Tidy** there. For debugging, open `Package.swift` in Xcode and attach the debugger to the running Tidy process.

### Test

```sh
scripts/check.sh
```

Builds everything and runs every test. The full output is saved in `build-log.txt`. `swift test` runs the tests alone.

### Build the .dmg yourself

```sh
scripts/make-app.sh
```

Don't use `sudo`. In a few minutes the script builds Tidy for Apple silicon and Intel, assembles `build/Tidy.app` (the app, the admin helper, the command-line tool and the icon), signs it ad hoc, makes `build/Tidy.dmg` and opens it. What it prints is also saved in `build/make-app-log.txt`.

Settings for the script, put before the command:

| Setting | What it does |
| --- | --- |
| `DEVELOPER_ID="Developer ID Application: Name (TEAMID)"` | signs with your Apple Developer ID and the hardened runtime, which the admin helper needs |
| `NOTARY_PROFILE=name` | also notarizes the app and the disk image, so they open on any Mac without a warning (needs `DEVELOPER_ID`; create the profile with `xcrun notarytool store-credentials`) |
| `BUNDLE_ID=com.you.tidy` | the app's id (default `com.example.tidy`). Settings and macOS permissions are tied to it. |
| `VERSION=x.y.z` | builds with that version number instead of the one in the `VERSION` file |
| `BUILD=YYYYMMDDHHmm` | overrides the build number (default: the build's UTC date and time); keep it increasing for updates |
| `NO_OPEN=1` | doesn't open the disk image at the end |

### Command-line tool

Included in the app at `Tidy.app/Contents/Helpers/tidy`, or run it with `swift run tidy …`:

| Command | What it does |
| --- | --- |
| `tidy scan` | lists system junk and its size |
| `tidy clean --dry-run` | shows what `tidy clean` would move to Quarantine |
| `tidy clean` | moves the selected junk to Quarantine, after you type yes. What needs administrator rights is skipped. |
| `tidy updates` | lists apps and Homebrew casks with newer versions |
| `tidy stats` | CPU, RAM, hard drive, network and the busiest processes |
| `tidy malware [--quarantine] [path…]` | scans for malware, and with `--quarantine` moves what it finds to Quarantine |
| `tidy quarantine` | lists what's in Quarantine |
| `tidy restore <batch-id>` | puts a quarantined batch back |

Configured package-cache discovery and integrated temporary-data cleanup are app features. The CLI scans the standard cache locations and does not run the new pruning actions.

### Project layout

| Path | What's there |
| --- | --- |
| `Sources/TidyApp` | the app (SwiftUI), one view per tab |
| `Sources/TidyCore` | all the logic: scanners, cleaning, Quarantine, the allowlist of safe paths, the malware scanner, update checks, system monitoring |
| `Sources/TidyHelper` | the optional admin helper |
| `Sources/tidy` | the command-line tool |
| `Sources/CYara` | libyara 4.6.0, the YARA engine, with its licenses in `NOTICE.md` |
| `Tests/TidyCoreTests` | the tests (XCTest) |
| `Resources` | the icon, `Info.plist`, the app's entitlements and the helper's launchd file |
| `scripts` | `make-app.sh` (app and .dmg), `check.sh` (build and test), `make-icon.py` (icon) |
| `VERSION` | Tidy's version number |
| `AGENTS.md` | instructions for evaluating version changes, preparing release notes and keeping this guide current |
| `.github/workflows/build.yml` | tests and builds pushes to `main` and `dev/**` plus PRs targeting `main`, and publishes each successful push to `main` as a release |

### Tech stack

| Part | What's used |
| --- | --- |
| Language | Swift 5.10 or later |
| Interface | SwiftUI, with AppKit where SwiftUI falls short (menu bar, Dock icon, opening apps and Finder) |
| Build | Swift Package Manager (`Package.swift`) and Xcode |
| Malware engine | [libyara](https://github.com/VirusTotal/yara) 4.6.0 (C), included as source, running Apple's XProtect rules |
| System frameworks | ServiceManagement (open at login, the admin helper, System Settings links), XPC (talking to the admin helper), Security (code signatures), CoreServices (when apps were last opened), CryptoKit (SHA-256), Combine |
| macOS tools it runs | `launchctl` (stops and restarts startup items it moves), `pkgutil` (what an installer package put on the Mac), `brew` (Homebrew updates, which apps Homebrew installed, and removing those apps), `osascript` (the administrator password prompt, asking Finder to open or empty the Trash and asking Mail to mark junk and trash as read), `diskutil` (identifying the startup disk before an eject request), `hdiutil`, `codesign` and `ditto` (installing an update), `open` |
| Packaging | `codesign` and `hdiutil`, optionally `notarytool` |
| Releases | GitHub Actions |

There are no third-party dependencies besides libyara.

### Branches and releases

`main` holds what's released. Changes are merged into `main` through pull requests. GitHub Actions tests and builds pushes to `main` and `dev/**` plus PRs targeting `main`, attaching the disk image to each run. Build jobs have read-only repository access; a separate publishing job can create a release only after a successful push to `main`. Actions are pinned to exact upstream release commits, and checkout credentials are not persisted. Every successful push to `main`, including a PR merge, publishes a release with `Tidy.dmg`, which is where **Check for Updates…** gets new builds.

Tidy has two version identifiers:

| Identifier | Source | Purpose |
| --- | --- | --- |
| `CFBundleShortVersionString` | `VERSION`, substituted by `scripts/make-app.sh` | Public application version, using `MAJOR.MINOR.PATCH` |
| `CFBundleVersion` | UTC build time in `YYYYMMDDHHmm` format | Identifies individual builds; the updater compares these numbers |

For every PR, evaluate the version impact as described in [AGENTS.md](AGENTS.md):

- **PATCH**, such as `1.0.0` → `1.0.1`: bug fixes, performance improvements and minor corrections.
- **MINOR**, such as `1.0.0` → `1.1.0`: compatible new features and functionality.
- **MAJOR**, such as `1.0.0` → `2.0.0`: breaking changes.
- **No increment:** documentation, tests or maintenance that leave shipped application behavior unchanged.

Update `VERSION` once when preparing an application release, using the highest applicable impact across its changes. Because the current workflow publishes every push to `main`, PRs that change application behavior need the version increment before merging. Combining several PRs into one release requires staging them and changing when publication runs; intermediate commits do not each need their own version. Documentation-only PRs can keep the public version even if the workflow publishes a new build.

The merged PR's title and description become the release notes Tidy shows; direct pushes use the commit message as a fallback. Describe the user-visible features, improvements and fixes, explain the version decision, and include relevant validation. Keep this README current with the behavior being released. Codex follows `AGENTS.md` to make that evaluation and update the version for an application release without a separate request for a manual bump.

### Acknowledgements

Tidy's malware scan runs on [YARA](https://virustotal.github.io/yara/) 4.6.0 by The YARA Authors, under the BSD 3-Clause License. One of its modules is under the Apache License 2.0. Both licenses are in `Sources/CYara/NOTICE.md` and ship inside Tidy.app, and About Tidy shows YARA's.
