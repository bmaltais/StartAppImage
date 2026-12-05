<p align="center">
  <!-- In a <picture>, GitHub does not wrap the image in a link to the file, so clicking it does nothing. -->
  <picture>
    <img alt="A tour of StartAppImage: the install card for a double-clicked AppImage, the manager with an update waiting and one click to update it, pointing an app at its GitHub releases with a live check of the link, settings that apply as you change them, and resizing and moving the window" src="screenshots/hero.avif" width="100%" />
  </picture>
</p>

<h1 align="center">StartAppImage</h1>

<p align="center">
  <b>AppImages, installed properly, for Omarchy.</b><br>
  Double-click an <code>.AppImage</code> to install it into your app launcher, then update, move,
  tweak and uninstall it from one themed window.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#tour">Tour</a> ·
  <a href="#configure">Configure</a> ·
  <a href="#commands">Commands</a> ·
  <a href="#security">Security</a> ·
  <a href="#update-and-remove">Update and remove</a> ·
  <a href="#contributing">Contributing</a>
</p>

## Install

```sh
sudo pacman -S --needed squashfs-tools
omarchy plugin add https://github.com/bmaltais/StartAppImage.git --enable
```

`squashfs-tools` provides `unsquashfs`, which reads an AppImage's name and icon without running it. Omarchy does not ship it, and installing an AppImage fails with "missing dependency: unsquashfs" until it is there.

That is all. A few seconds after the shell loads, the **settings window** opens once and offers to switch on the three things that make StartAppImage feel built in. **Enable recommended** turns them all on; **Not now** leaves everything as it was.

| Setting | What it does | Recommended |
|---|---|---|
| **App launcher entry** | Adds **StartAppImage** to your app launcher (SUPER + space) with its icon | On |
| **Open `.AppImage` files with** | Makes StartAppImage the program that opens them, so a double-click shows the install card | StartAppImage, replacing any app that opens them today (it is remembered, see below) |
| **Command line** | Links `~/.local/bin/startappimage` so you can use it in a terminal | On, unless that path is taken |

Every change in the settings window **applies the moment you make it**, as in StartBar; there is no Apply button. Both settings windows, the main one and each app's, carry a small **SETTINGS** label under their title (an app's also shows its version), and a **Find a setting** search at the top.

- **Another app already opens AppImages?** The window names it ("Today these files open with *X*"). StartAppImage takes over and remembers *X*; switch the setting back later, from the window or with `setup --handler false`, and *X* gets the files back. Pick **Keep X** to leave it in charge from the start.
- **Something else at `~/.local/bin/startappimage`?** It is left alone and the window says so.
- **Change your mind.** The gear button in the manager (or `omarchy-shell io.github.bmaltais.startappimage setup`) opens the settings window over the manager with what is on right now.

<img src="screenshots/settings-window.png" alt="The settings window floating over the manager: pages on the left (General, Bar, Updates, Window), the settings of the chosen page on the right, and a footer with Reset to defaults" width="620">

Only your home folder is touched. Everything the plugin needs (`bash`, `curl`, `jq`, `notify-send`) comes with Omarchy, except `unsquashfs` (package `squashfs-tools`, installed in the first step above); the setup card offers to install whatever is missing.

Prefer the terminal? `startappimage setup --launcher true --handler true --cli true` does the same for those three, and `startappimage integration` prints the current state as JSON. `register` and `unregister` still work.

## Tour

### Double-click to install

<img src="screenshots/card.png" alt="The install card for PdfCraft: icon, description, version, size, where it comes from and where it goes, with Uninstall, Run once, Reinstall and Open installed" width="520">

Opening an `.AppImage` from your file manager shows a small card instead of running it blindly: its icon, name, description, version and size, where the file comes from and where it will be kept.

- **A new app** offers **Install**, **Run once** or **Cancel**. Installing shows its progress, with the log one click away, then **Open** or **Done**.
- **An app that is already installed** says so, with both versions when they differ, and makes **Open installed** the main action. **Replace** (or **Reinstall**), **Run once** and **Uninstall** (after a confirmation) are beside it.
- **Where it goes.** Pick a folder AppImages already live in, such as `~/Applications`, or any other folder in your home. The folder you choose is remembered for the next install.

`Enter` takes the main action and `Esc` closes the card.

### The manager

<img src="screenshots/manager.png" alt="StartAppImage's manager listing installed AppImages, with search, per-app settings and uninstall" width="620">

Open **StartAppImage** from the app launcher, or bind a key to it (see [Commands](#commands)).

- **One row per app.** Its icon, name, version and where it came from, with a dot that turns to your accent colour when an update is waiting.
- **Open, settings, uninstall.** Three buttons on every row. Uninstall asks first. A click anywhere on a row highlights it.
- **Updates.** Apps installed from a GitHub release are checked every six hours by default (change it, or turn it off, in the settings window or with `setup --check-hours N`). A system popup with **Update** and **Open manager** buttons appears when something new is out. **Update** and **Update all** appear when there is something to update.
- **First run.** If a package StartAppImage needs is missing (`curl`, `jq`, `squashfs-tools`, `xdg-utils`, `fuse2`), the setup card shows an **Install** button that opens a terminal and asks for your password. `startappimage deps --install` does the same.
- **Updates itself.** The settings window's Updates page shows whether a newer StartAppImage release is out, with an **Update** button; `startappimage self-update` does the same, moving the plugin's git checkout to exactly that release and restarting the Omarchy shell. After `omarchy plugin update`, run `omarchy restart shell`: the shell otherwise keeps showing the old windows.
- **Install from anywhere.** **Install AppImage…** takes a file path, a download URL or `github:owner/repo` or a github.com/owner/repo link (its `/releases` page, one `/releases/tag/…` page or a release download link). A repository with only pre-releases installs and updates from the newest one that has an AppImage.
- **Apps installed by something else.** Any launcher entry that starts an `.AppImage` is adopted and tagged `EXTERNAL`, so apps put there by another launcher are listed too. You can open, configure and uninstall them like the rest. Uninstalling an external app deletes its file, so the confirmation asks "Delete the app?". StartAppImage does not update them unless you give them an update source.
- **Bar icon (optional).** Switch on "Bar icon" in the settings window (or `setup --bar-icon true`) for an icon on the Omarchy bar that opens the manager and lights up when an update is waiting.
- **Move and resize.** Drag the top strip to move the window and the bottom-right corner to resize it. It reopens where you left it; double-click the corner to go back to the default. Remembering size and position are two switches under **Window** in the settings window (`setup --remember-size false`, `--remember-position false`).
- **Search and keyboard.** Type to search. `Up` and `Down` move, `Enter` opens, `Ctrl+U` updates, `Delete` uninstalls and `Esc` clears the search, then closes.

### Per-app settings

<img src="screenshots/settings.png" alt="PdfCraft's settings window over the manager: pages General, Updates and Location, with name, launcher visibility and launch options" width="620">

The cog on a row opens that app's settings in the same window as the main settings, over the manager, with pages for **General** (name, show in the app launcher, launch options), **Updates** (the source) and **Location** (the folder). Like the main settings, every change applies the moment you make it; text boxes save on Enter or when you click away.

The **Source** setting, on the Updates page, takes any GitHub link: paste a repo, a `/releases` page, `github:owner/repo` or plain `owner/repo`, and it checks the link as you type: it shows the latest version and the AppImage it would pick for your CPU, or says what is wrong. `startappimage resolve <link>` prints the same as JSON.

### Colours

Colours, fonts and corner radius follow the current Omarchy theme live.

## Configure

| Setting | What it does |
|---|---|
| **Name** | The name shown in the app launcher |
| **Location** | Moves the AppImage to another folder in your home. The launcher entry follows |
| **Launch options** | Extra arguments added to the launcher command, for instance `--ozone-platform=wayland --no-sandbox` |
| **Update source** | A GitHub `owner/repo` (a repository URL works too) whose releases are checked for updates. Empty means no updates |
| **In the app launcher** | Show or hide the app in the launcher without uninstalling it |

Each app is recorded in `~/.local/share/startappimage/<app>.env`, and the folder used for new installs in `~/.config/startappimage/config`. Every app remembers where its file is, so changing the default folder never breaks the apps you already installed.

## Commands

Run these with `omarchy-shell io.github.bmaltais.startappimage <command>`, for instance from a key binding:

| Command | Does |
|---|---|
| `open` | Shows or hides the manager |
| `install FILE` | Shows the install card for a file |
| `settings APP` | Opens an app's settings |
| `check` | Checks for updates now |
| `close` | Closes the window |

The command line works on its own too:

| Command | Does |
|---|---|
| `startappimage add FILE\|URL\|github:owner/repo [NAME] [--dir FOLDER]` | Installs an AppImage |
| `startappimage list [--json]` | Lists installed apps |
| `startappimage check [--json]`, `update [APP]` | Looks for updates, installs them |
| `startappimage config APP`, `set APP …` | Reads or changes an app's settings (`--name`, `--dir`, `--args`, `--source`, `--hidden`) |
| `startappimage setup [--launcher B] [--handler B] [--cli B] [--bar-icon B] [--check-hours N] [--remember-size B] [--remember-position B]`, `integration` | Applies those settings (`B` is `true` or `false`, `N` is hours, 0 = never), or prints what is on |
| `startappimage remove APP` | Uninstalls an app and everything that was created for it |
| `startappimage run FILE\|APP` | Runs a file, or an installed app by name |
| `startappimage info FILE`, `locations` | Prints an AppImage's details, or the known install folders, as JSON |
| `startappimage register`, `unregister` | Sets or clears StartAppImage as the handler for `.AppImage` files |

Without the plugin loaded, opening an `.AppImage` falls back to a simple picker.

## Security

Plugins run unsandboxed, so here is what this one does.

- **Reading an AppImage does not run it.** The name and icon are read straight from the file's squashfs with `unsquashfs`, so previewing or cancelling never executes it. Install, Run once and update checks are different: those run the app, so only install AppImages you trust.
- **Downloads** use `curl` over the address you give. Updates from GitHub are not checked against a published digest, so only add update sources you trust.
- **Files** are only created, moved or deleted inside your home folder. Install and move folders outside it are refused, and so is deleting anything that is not an `.AppImage`.
- **Nothing is installed system-wide.** It needs no administrator rights and runs no background service of its own: updates are checked by a timer inside the shell.

## Update and remove

```sh
omarchy plugin update io.github.bmaltais.startappimage --yes && omarchy restart shell
```

Your apps and settings are kept: they live in your home folder, not in the plugin folder.

To remove it, uninstall the apps you no longer want from the manager first, then:

```sh
~/.config/omarchy/plugins/io.github.bmaltais.startappimage/bin/startappimage unregister
omarchy plugin remove io.github.bmaltais.startappimage
```

`unregister` switches off all three setup choices: it removes the launcher entry and icon, gives the file-type association back to the app that had it, and deletes the `~/.local/bin/startappimage` link if it is ours. Apps you installed stay installed and keep working.

## A different take

[AppImage for Omarchy](https://github.com/glasschan/appimage-for-omarchy) is another AppImage manager for the Omarchy bar, with more update sources and checksum-verified updates. StartAppImage is smaller and is built around the double-click install card, per-app settings and a plain shell-script backend.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the layout and the development install.

## License

MIT
