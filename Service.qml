// StartAppImage: install, update and remove AppImages from the Omarchy shell.
// This file owns the state, every call to bin/startappimage, the IPC entry
// points and the window. ManagerView.qml and InstallView.qml draw what is in it.
//
//   omarchy-shell io.github.bmaltais.startappimage open            toggle the manager
//   omarchy-shell io.github.bmaltais.startappimage install <file>  show the install card
//   omarchy-shell io.github.bmaltais.startappimage setup           show the setup card
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons
import qs.Ui

Item {
  id: root

  // Injected by omarchy-shell (the plugin service loader).
  property var shell: null

  readonly property string cli: Qt.resolvedUrl("bin/startappimage").toString().replace("file://", "")
  readonly property int shadow: Style.space(14)
  readonly property int radius: Math.max(Style.cornerRadius, Style.space(10))

  // ---- what the window shows ----------------------------------------------
  property bool shown: false
  property string view: "manager"            // "manager" | "install"
  // The settings windows float over the manager rather than replacing it: the main settings
  // (setupOpen), or one app's (appSettingsOpen).
  property bool setupOpen: false
  property bool appSettingsOpen: false
  // The overlay is shown once what it holds has loaded, so it never flashes empty.
  readonly property bool settingsOverlay: (root.setupOpen && root.integLoaded)
    || (root.appSettingsOpen && root.settingsState !== "loading" && root.locationsReady)
  function closeOverlay() { if (root.appSettingsOpen) root.closeSettings(); else root.closeSetup() }
  property var targetScreen: null

  // The window is only mapped once what it shows has loaded, so it never flashes
  // an empty list or a blank install card. If loading is slow it appears anyway.
  property bool listLoaded: false
  property bool slow: false
  readonly property bool ready: root.slow || (root.view === "manager" ? root.listLoaded
    : (root.installState !== "loading" && root.locationsReady))
  onShownChanged: {
    root.slow = false
    if (root.shown) slowTimer.restart()
  }
  Timer { id: slowTimer; interval: 700; onTriggered: root.slow = true }

  // ---- installed apps -------------------------------------------------------
  property var apps: []
  property var updates: ({})                 // id -> latest version
  readonly property int updateCount: Object.keys(updates).length
  property string busyId: ""                 // app being updated/removed, "" when idle
  property bool checking: false
  property string notice: ""
  property bool noticeIsError: false
  property var notified: ({})

  // ---- the install card -----------------------------------------------------
  property string installFile: ""
  property var meta: ({})
  property string installState: "idle"       // loading | ready | installing | done | failed
  property string installLog: ""
  property string installedId: ""
  property var locations: ({ "default": "", "options": [] })
  property string installDir: ""
  property bool locationsReady: false

  // ---- setup: launcher entry, file handler, command line ---------------------
  property var integ: ({})
  property bool integLoaded: false
  property bool setupBusy: false
  property bool offerSetup: false            // true while the one-time check runs
  property var missingDeps: []               // packages `deps` reports as not installed
  property var self: ({})                    // this plugin: {current, latest, available}

  // ---- per-app settings --------------------------------------------------------
  property var settingsApp: ({})
  property var cfg: ({})
  property string settingsState: "idle"      // loading | ready | saving
  property string settingsError: ""
  property string settingsErrorField: ""   // "source", "dir", ... or empty when it belongs to no one setting
  readonly property string home: Quickshell.env("HOME")
  // Folders to offer: where AppImages already live, plus the app's own folder if it is elsewhere.
  readonly property var locationOptions: {
    var opts = (root.locations.options || []).slice()
    var extra = [root.meta.installedDir, root.cfg.dir]
    extra.forEach(function (d) {
      if (d && !opts.some(function (o) { return o.path === d })) opts.unshift({ path: d, apps: 0 })
    })
    return opts
  }

  // ---- window control ---------------------------------------------------------
  function focusedScreen() {
    var monitor = Hyprland.focusedMonitor
    var screens = Quickshell.screens
    for (let i = 0; i < screens.length; i++) {
      if (monitor && screens[i].name === monitor.name) return screens[i]
    }
    return screens.length ? screens[0] : null
  }

  function toPath(url) {
    var s = String(url)
    return s.indexOf("file://") === 0 ? decodeURIComponent(s.substring(7)) : s
  }

  function showManager() {
    root.setupOpen = false
    root.appSettingsOpen = false
    root.view = "manager"
    root.targetScreen = root.focusedScreen()
    root.shown = true
    root.refresh()
    root.check()
  }

  function short(path) {
    return root.home !== "" && String(path).indexOf(root.home) === 0 ? "~" + String(path).substring(root.home.length) : path
  }

  // Preselect the app's current folder when it is installed, else the remembered default.
  function chooseDir() {
    if (root.installState !== "ready" || !root.locationsReady) return
    root.installDir = root.meta.installedDir || root.locations["default"]
  }

  function showInstall(path) {
    root.installFile = root.toPath(path)
    root.meta = ({})
    root.locationsReady = false
    root.installDir = ""
    locProc.running = true
    root.installLog = ""
    root.installedId = ""
    root.installState = "loading"
    root.setupOpen = false
    root.appSettingsOpen = false
    root.view = "install"
    root.targetScreen = root.focusedScreen()
    root.shown = true
    infoProc.command = [root.cli, "info", root.installFile]
    infoProc.running = true
  }

  function close() { root.setupOpen = false; root.appSettingsOpen = false; root.shown = false }
  function closeSetup() { root.setupOpen = false; Qt.callLater(function () { managerView.focusSearch() }) }

  function showSetup() {
    root.integLoaded = false
    // The manager stays behind it: opened first when it was not already showing.
    if (!root.shown || root.view !== "manager") {
      root.view = "manager"
      root.targetScreen = root.focusedScreen()
      root.shown = true
      root.refresh()
    }
    root.appSettingsOpen = false
    root.setupOpen = true
    integProc.running = true
    depsProc.running = true
    selfProc.running = true
  }

  // In a terminal: installing asks for a password, and updating reloads this plugin, so neither can be a child of it.
  function inTerminal(args) {
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation",
      "'" + root.cli.replace(/'/g, "'\\''") + "' " + args])
  }
  function installDeps() { root.inTerminal("deps --install") }
  function updateSelf() { root.inTerminal("self-update") }

  function skipSetup() {
    skipProc.running = true
    root.closeSetup()
  }

  // Setup changes go one at a time, in the order they were made; the settings window
  // stays open, and reads the real state back once the last one is done.
  property var setupQueue: []
  function applySetting(args) {
    root.setupQueue = root.setupQueue.concat([args])
    root.runNextSetup()
  }
  function runNextSetup() {
    if (setupProc.running) return
    if (root.setupQueue.length === 0) { root.setupBusy = false; integProc.running = true; return }
    root.setupBusy = true
    setupProc.command = [root.cli, "setup"].concat(root.setupQueue[0], ["--json"])
    root.setupQueue = root.setupQueue.slice(1)
    setupProc.running = true
  }

  function showSettings(app) {
    root.settingsApp = app
    root.cfg = ({})
    root.settingsError = ""
    root.settingsState = "loading"
    // The manager stays behind it: opened first when it was not already showing.
    if (!root.shown || root.view !== "manager") {
      root.view = "manager"
      root.targetScreen = root.focusedScreen()
      root.shown = true
      root.refresh()
    }
    root.setupOpen = false
    root.appSettingsOpen = true
    locProc.running = true
    cfgProc.command = [root.cli, "config", app.id]
    cfgProc.running = true
  }

  function closeSettings() { root.appSettingsOpen = false; Qt.callLater(function () { managerView.focusSearch() }) }

  // ---- update source preview: what a pasted link points at ------------------------
  property var resolved: ({})                 // result of `resolve` for resolveAsked
  property string resolveAsked: ""            // the input `resolved` answers
  property string resolveWanted: ""           // the latest input the UI asked about
  readonly property bool resolving: resolveWanted !== "" && resolveWanted !== resolveAsked

  function resolveSource(input) {
    root.resolveWanted = input.trim()
    if (root.resolveWanted === "") { root.resolved = ({}); root.resolveAsked = ""; return }
    if (!resolveProc.running) resolveProc.start()
  }

  // ---- a typed folder: the CLI says whether it is allowed -------------------------
  property var folderResult: ({})
  property string folderAsked: ""
  property string folderWanted: ""
  function checkFolder(input) {
    root.folderWanted = input.trim()
    if (root.folderWanted === "") { root.folderResult = ({}); root.folderAsked = ""; return }
    if (!folderProc.running) folderProc.start()
  }

  // One app's settings go one at a time, in the order they were made; the window stays open and
  // the settings are read back when the last one is done.
  property var settingsQueue: []
  property bool settingsBusy: false
  function applyAppSetting(args) {
    root.settingsError = ""
    root.settingsErrorField = ""
    root.settingsQueue = root.settingsQueue.concat([args])
    root.runNextAppSetting()
  }
  function runNextAppSetting() {
    if (setProc.running) return
    if (root.settingsQueue.length === 0) {
      root.settingsBusy = false
      cfgProc.command = [root.cli, "config", root.settingsApp.id]
      cfgProc.running = true
      return
    }
    root.settingsBusy = true
    setProc.command = [root.cli, "set", root.settingsApp.id].concat(root.settingsQueue[0], ["--json"])
    root.settingsQueue = root.settingsQueue.slice(1)
    setProc.running = true
  }

  function say(text, isError) {
    root.notice = text
    root.noticeIsError = !!isError
    noticeTimer.restart()
  }

  // ---- install card actions ----------------------------------------------------
  function startInstall() {
    root.installLog = ""
    root.installState = "installing"
    installProc.command = root.installDir !== ""
      ? [root.cli, "add", root.installFile, "--dir", root.installDir, "--json"]
      : [root.cli, "add", root.installFile, "--json"]
    installProc.running = true
  }

  function uninstallFromCard() {
    root.installLog = ""
    root.installState = "removing"
    removeProc.command = [root.cli, "remove", root.meta.id, "--json"]
    removeProc.running = true
  }

  function runOnce() {
    Quickshell.execDetached([root.cli, "run", root.installFile])
    root.close()
  }

  function openInstalled() {
    Quickshell.execDetached([root.cli, "run", root.installedId !== "" ? root.installedId : root.meta.id])
    root.close()
  }

  // ---- manager actions ------------------------------------------------------------
  function refresh() { if (!listProc.running) listProc.running = true }
  function check() {
    if (checkProc.running) return
    root.checking = true
    checkProc.running = true
  }

  function openApp(app) {
    Quickshell.execDetached([root.cli, "run", app.id])
    root.close()
  }

  function runAction(args, busy, done, updated) {
    if (actionProc.running) return
    root.busyId = busy
    actionProc.updated = updated || ""
    actionProc.done = done
    actionProc.last = ""
    actionProc.command = [root.cli].concat(args)
    actionProc.running = true
  }

  function updateApp(id) { root.runAction(["update", id], id, "Updated", id) }
  function updateAll() { root.runAction(["update"], "*", "Everything is up to date", "*") }
  function removeApp(id) { root.runAction(["remove", id], id, "Uninstalled") }
  function addSource(source) { root.runAction(["add", source], "+", "Installed") }

  // ---- IPC -------------------------------------------------------------------------
  IpcHandler {
    target: "io.github.bmaltais.startappimage"
    function open(): void { if (root.shown && root.view === "manager") root.close(); else root.showManager() }
    function install(path: string): void { root.showInstall(path) }
    function settings(id: string): void {
      var app = root.apps.filter(function (a) { return a.id === id })[0] || { id: id }
      root.showSettings(app)
    }
    function setup(): void { root.showSetup() }
    function close(): void { root.close() }
    function check(): void { root.check() }
  }

  // ---- processes ---------------------------------------------------------------------
  Process {
    id: listProc
    command: [root.cli, "list", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { root.apps = JSON.parse(text) } catch (e) { root.apps = [] }
        root.listLoaded = true
      }
    }
  }

  Process {
    id: integProc
    command: [root.cli, "integration"]
    stdout: StdioCollector {
      onStreamFinished: {
        var info = ({})
        try { info = JSON.parse(text) } catch (e) {}
        root.integ = info
        // The one-time offer only opens the card when setup has not been answered yet.
        if (root.offerSetup) {
          root.offerSetup = false
          if (info.cli && !info.done) { root.showSetup(); return }
        }
        root.integLoaded = true
      }
    }
  }

  Process {
    id: depsProc
    command: [root.cli, "deps"]
    stdout: StdioCollector {
      onStreamFinished: root.missingDeps = text.split("\n").filter(function (l) { return l !== "" })
    }
  }
  Timer { interval: 3000; repeat: true; running: root.setupOpen && root.missingDeps.length > 0; onTriggered: depsProc.running = true }

  Process {
    id: selfProc
    command: [root.cli, "self-update", "--check", "--json"]
    stdout: StdioCollector {
      onStreamFinished: { try { root.self = JSON.parse(text) } catch (e) { root.self = ({}) } }
    }
  }

  Process { id: skipProc; command: [root.cli, "setup", "--done"] }

  Process {
    id: setupProc
    property string last: ""
    // stdout is {ok} or {ok: false, field, error}; a failure the CLI could not put in JSON is a plain stderr line.
    stdout: SplitParser {
      onRead: line => { try { const r = JSON.parse(line); if (!r.ok) setupProc.last = r.error } catch (e) {} }
    }
    stderr: SplitParser { onRead: line => { if (setupProc.last === "") setupProc.last = line.replace(/^startappimage: /, "") } }
    onStarted: { setupProc.last = ""; console.log("startappimage setup:", JSON.stringify(setupProc.command)) }
    onExited: (code, status) => {
      console.log("startappimage setup exited", code, status, setupProc.last)
      // A change that failed is said as a notification; reading the state back flips its switch back.
      if (code !== 0) Quickshell.execDetached(["notify-send", "-a", "StartAppImage", "-u", "critical", "Setting was not applied",
        setupProc.last !== "" ? setupProc.last : "exit code " + code])
      root.runNextSetup()
    }
  }

  Process {
    id: checkProc
    command: [root.cli, "check", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        var found = ({})
        try {
          JSON.parse(text).forEach(function (u) { found[u.id] = u.latest })
        } catch (e) {}
        root.updates = found
        root.announce()
      }
    }
    onExited: root.checking = false
  }

  Process {
    id: locProc
    command: [root.cli, "locations"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { root.locations = JSON.parse(text) } catch (e) { root.locations = ({ "default": "", "options": [] }) }
        root.locationsReady = true
        root.chooseDir()
      }
    }
  }

  Process {
    id: cfgProc
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          root.cfg = JSON.parse(text)
          root.settingsState = "ready"
        } catch (e) {
          root.settingsError = "Could not read this app's settings."
          root.settingsState = "ready"
        }
      }
    }
  }

  // The size and place the manager was last left at.
  Process {
    running: true
    command: [root.cli, "window"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          const w = JSON.parse(text)
          win.sizeW = w.w > 0 ? w.w : 0
          win.sizeH = w.h > 0 ? w.h : 0
          win.dragX = w.x
          win.dragY = w.y
          win.sSizeW = w.setup.w > 0 ? w.setup.w : 0
          win.sSizeH = w.setup.h > 0 ? w.setup.h : 0
          win.sDragX = w.setup.x
          win.sDragY = w.setup.y
        } catch (e) {}
      }
    }
  }

  Process {
    id: resolveProc
    property string asked: ""
    function start() { asked = root.resolveWanted; command = [root.cli, "resolve", asked]; running = true }
    stdout: StdioCollector {
      onStreamFinished: {
        var r = ({})
        try { r = JSON.parse(text) } catch (e) { r = ({ ok: false, kind: "network", error: "Could not check this source" }) }
        if (resolveProc.asked === root.resolveWanted) { root.resolved = r; root.resolveAsked = resolveProc.asked }
      }
    }
    // The field changed while this ran: ask again with the newest text.
    onExited: if (root.resolveWanted !== "" && root.resolveWanted !== resolveProc.asked) resolveProc.start()
  }

  Process {
    id: folderProc
    property string asked: ""
    function start() { asked = root.folderWanted; command = [root.cli, "folder", asked]; running = true }
    stdout: StdioCollector {
      onStreamFinished: {
        var r = ({})
        try { r = JSON.parse(text) } catch (e) { r = ({ ok: true }) }  // unreadable: let `set` decide when it is applied
        if (folderProc.asked === root.folderWanted) { root.folderResult = r; root.folderAsked = folderProc.asked }
      }
    }
    onExited: if (root.folderWanted !== "" && root.folderWanted !== folderProc.asked) folderProc.start()
  }

  Process {
    id: setProc
    // stdout is {ok, id} or {ok: false, field, error}; field is the setting a failure belongs to, or empty.
    stdout: SplitParser {
      onRead: line => {
        try {
          const r = JSON.parse(line)
          if (!r.ok) { root.settingsError = r.error; root.settingsErrorField = r.field }
        } catch (e) { root.settingsError = line }
      }
    }
    // A failure the CLI could not put in JSON (jq missing) is a plain line here.
    stderr: SplitParser { onRead: line => { if (root.settingsError === "") root.settingsError = line.replace(/^startappimage: /, "") } }
    onExited: code => {
      if (code !== 0 && root.settingsError === "") root.settingsError = "Could not save the setting."
      // The list and the update check follow what changed; the window stays open.
      root.refresh()
      root.check()
      root.runNextAppSetting()
    }
  }

  Process {
    id: infoProc
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          root.meta = JSON.parse(text)
          root.installState = "ready"
          root.chooseDir()
        } catch (e) {
          // The CLI's own reason (stderr) is kept; this is only for output that was not JSON at all.
          if (root.installLog.trim() === "") root.installLog = "Could not read this file."
          root.installState = "failed"
        }
      }
    }
    stderr: SplitParser { onRead: line => root.installLog += line + "\n" }
    onExited: code => { if (code !== 0) root.installState = "failed" }
  }

  Process {
    id: installProc
    // Progress is on stderr; stdout is the one JSON result, {ok, id, name} or {ok: false, error}.
    stdout: SplitParser {
      onRead: line => {
        var r = ({})
        try { r = JSON.parse(line) } catch (e) { root.installLog += line + "\n"; return }
        if (r.ok) { root.installedId = r.id; root.installLog += "Installed " + r.name + " (" + r.id + ")\n" }
        else root.installLog += r.error + "\n"
      }
    }
    stderr: SplitParser { onRead: line => root.installLog += line + "\n" }
    onExited: code => {
      root.installState = code === 0 ? "done" : "failed"
      root.refresh()
      root.check()
    }
  }

  Process {
    id: removeProc
    // stdout is {ok, id} or {ok: false, error}.
    stdout: SplitParser {
      onRead: line => {
        try {
          const r = JSON.parse(line)
          root.installLog += (r.ok ? "Removed " + r.id : r.error) + "\n"
        } catch (e) { root.installLog += line + "\n" }
      }
    }
    stderr: SplitParser { onRead: line => root.installLog += line + "\n" }
    onExited: code => {
      root.installState = code === 0 ? "removed" : "failed"
      root.refresh()
      root.check()
    }
  }

  Process {
    id: actionProc
    property string done: ""
    property string last: ""
    property string updated: ""     // the app (or "*" for all) an update was run for
    stdout: SplitParser { onRead: line => actionProc.last = line }
    stderr: SplitParser { onRead: line => actionProc.last = line }
    onExited: code => {
      root.busyId = ""
      // An update that worked is no longer waiting. Say so at once: until the check below finishes, the row would
      // otherwise show "Update available" again for a moment, as if the click had not taken.
      if (code === 0 && actionProc.updated !== "") {
        if (actionProc.updated === "*") root.updates = ({})
        else { const next = Object.assign({}, root.updates); delete next[actionProc.updated]; root.updates = next }
      }
      root.say(code === 0 ? done : (last !== "" ? last : "Something went wrong"), code !== 0)
      root.refresh()
      root.check()
    }
  }

  // ---- background update check --------------------------------------------------------
  function announce() {
    var fresh = []
    for (const id in root.updates) {
      if (root.notified[id] !== root.updates[id]) fresh.push(id)
    }
    if (fresh.length === 0) return
    var next = Object.assign({}, root.notified)
    fresh.forEach(function (id) { next[id] = root.updates[id] })
    root.notified = next
    if (root.shown) return
    notifyProc.command = ["notify-send", "-a", "StartAppImage", "-i", "startappimage",
      "-A", "update=Update", "-A", "open=Open manager",
      fresh.length === 1 ? "Update available" : fresh.length + " updates available",
      fresh.map(function (id) { return id + " " + root.updates[id] }).join(", ")]
    notifyProc.running = true
  }

  // notify-send -A prints the chosen action when the popup is clicked, then exits.
  Process {
    id: notifyProc
    stdout: StdioCollector {
      onStreamFinished: {
        var choice = text.trim()
        if (choice === "update") root.updateAll()
        else if (choice === "open") root.showManager()
      }
    }
  }

  Timer { interval: 20000; running: root.checkHours > 0; onTriggered: root.check() }
  // Once the shell has settled, offer setup if it has never been answered.
  Timer { interval: 4000; running: true; onTriggered: { root.offerSetup = true; integProc.running = true } }
  // Hours between background checks; 0 turns them off. Set on the setup card.
  // The values and their defaults come from `startappimage integration`; until it has been read, remember and do not check.
  readonly property bool rememberSize: root.integ.defaults ? root.integ.rememberSize : true
  readonly property bool rememberPosition: root.integ.defaults ? root.integ.rememberPosition : true
  readonly property int checkHours: root.integ.defaults ? root.integ.checkHours : 0
  Timer { interval: Math.max(1, root.checkHours) * 60 * 60 * 1000; running: root.checkHours > 0; repeat: true; onTriggered: root.check() }
  Timer { id: noticeTimer; interval: 6000; onTriggered: root.notice = "" }

  // ---- the window ------------------------------------------------------------------------
  // Quickshell makes PanelWindow through a platform backend, which its type information calls uncreatable.
  PanelWindow { // qmllint disable uncreatable-type
    id: win
    visible: root.shown && root.ready
    screen: root.targetScreen
    color: "transparent"
    anchors.left: true
    anchors.right: true
    anchors.top: true
    anchors.bottom: true
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-startappimage"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    // The card opens centred; dragging its top strip moves it. The offsets are from
    // the centre, so the card stays where it was put when its size changes between views.
    property real dragX: 0
    property real dragY: 0
    // Where the card was last left is remembered across restarts (see `startappimage window`);
    // opening it again puts it back, kept on the screen in case the screen has changed.
    // (The window has no size until it is shown, so the check waits for one.)
    onHeightChanged: if (visible) { win.moveBy(0, 0); win.moveSetupBy(0, 0) }
    onVisibleChanged: if (visible) {
      if (!root.rememberPosition) { win.dragX = 0; win.dragY = 0; win.sDragX = 0; win.sDragY = 0 }
      if (!root.rememberSize) { win.sizeW = 0; win.sizeH = 0; win.sSizeW = 0; win.sSizeH = 0 }
    }

    // The settings window moves and resizes the same way, with its own offsets and size.
    property real sDragX: 0
    property real sDragY: 0
    property real sSizeW: 0
    property real sSizeH: 0
    function saveSetupWindow(withSize) {
      var args = [root.cli, "window"]
      if (root.rememberPosition) args.push("--setup-offset", Math.round(win.sDragX) + "," + Math.round(win.sDragY))
      if (withSize && root.rememberSize && win.sSizeW > 0) args.push("--setup-size", Math.round(win.sSizeW) + "x" + Math.round(win.sSizeH))
      if (args.length > 2) Quickshell.execDetached(args)
    }
    function resetSetupWindow() {
      win.sSizeW = 0; win.sSizeH = 0; win.sDragX = 0; win.sDragY = 0
      Quickshell.execDetached([root.cli, "window", "--reset-setup"])
    }
    function resizeSetupBy(dx, dy) {
      var w = Math.max(Style.space(560), Math.min(win.width - Style.space(40), setupFrame.width + dx))
      var h = Math.max(Style.space(360), Math.min(win.height - Style.space(40), setupFrame.height + dy))
      win.sDragX += (w - setupFrame.width) / 2
      win.sDragY += (h - setupFrame.height) / 2
      win.sSizeW = w
      win.sSizeH = h
    }
    function moveSetupBy(dx, dy) {
      if (win.width <= 0 || win.height <= 0) return
      var grab = Style.space(60)
      var maxX = (win.width + setupFrame.width) / 2 - grab
      var minY = -(win.height - setupFrame.height) / 2
      var maxY = (win.height + setupFrame.height) / 2 - grab
      win.sDragX = Math.max(-maxX, Math.min(maxX, win.sDragX + dx))
      win.sDragY = Math.max(minY, Math.min(maxY, win.sDragY + dy))
    }

    function saveWindow(withSize) {
      var args = [root.cli, "window"]
      if (root.rememberPosition) args.push("--offset", Math.round(win.dragX) + "," + Math.round(win.dragY))
      if (withSize && root.rememberSize && win.sizeW > 0) args.push("--size", Math.round(win.sizeW) + "x" + Math.round(win.sizeH))
      if (args.length > 2) Quickshell.execDetached(args)
    }
    function resetWindow() {
      win.sizeW = 0; win.sizeH = 0; win.dragX = 0; win.dragY = 0
      Quickshell.execDetached([root.cli, "window", "--reset"])
    }
    // The manager can be resized from its bottom-right corner. 0 means the default size;
    // a chosen size is kept until the shell restarts.
    property real sizeW: 0
    property real sizeH: 0
    // The top-left corner stays put: the card is centred plus an offset, so a change of
    // size moves the centre by half of it.
    function resizeBy(dx, dy) {
      var w = Math.max(Style.space(480), Math.min(win.width - Style.space(40), frame.width + dx))
      var h = Math.max(Style.space(300), Math.min(win.height - Style.space(40), frame.height + dy))
      win.dragX += (w - frame.width) / 2
      win.dragY += (h - frame.height) / 2
      win.sizeW = w
      win.sizeH = h
    }
    // Keeps the card on the screen: at least the top strip stays reachable.
    function moveBy(dx, dy) {
      if (win.width <= 0 || win.height <= 0) return
      var grab = Style.space(60)
      var maxX = (win.width + frame.width) / 2 - grab
      var minY = -(win.height - frame.height) / 2
      var maxY = (win.height + frame.height) / 2 - grab
      win.dragX = Math.max(-maxX, Math.min(maxX, win.dragX + dx))
      win.dragY = Math.max(minY, Math.min(maxY, win.dragY + dy))
    }

    // Click outside the card to dismiss it.
    Rectangle {
      anchors.fill: parent
      color: Color.menu.scrim
      MouseArea { anchors.fill: parent; onClicked: { if (root.setupOpen || root.appSettingsOpen) root.closeOverlay(); else root.close() } }
    }

    RectangularShadow {
      anchors.fill: frame
      radius: frame.radius
      blur: root.shadow
      offset.y: Style.space(4)
      color: Qt.rgba(0, 0, 0, 0.6)
    }

    Rectangle {
      id: frame
      anchors.centerIn: parent
      anchors.horizontalCenterOffset: win.dragX
      anchors.verticalCenterOffset: win.dragY
      width: root.view === "manager" ? (win.sizeW > 0 ? win.sizeW : Style.space(640)) : Style.space(520)
      height: root.view === "install" ? installView.implicitHeight
        : win.sizeH > 0 ? win.sizeH
        : Math.max(Style.space(300), Math.min(managerView.implicitHeight, Style.space(580), (win.screen ? win.screen.height : 900) - Style.space(80)))
      radius: root.radius
      color: Color.menu.background
      border.width: Style.normalBorderWidth
      border.color: Util.alpha(Color.foreground, 0.14)
      focus: true
      Keys.onEscapePressed: root.close()

      // Swallow clicks so they do not reach the dismiss area behind the card.
      MouseArea { anchors.fill: parent }

      // Drag the top strip to move the card. The card moves with the pointer, so the
      // pointer's place on it stays put and each move is the distance from the press.
      // Declared before the views so their own buttons and fields sit above it.
      MouseArea {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Style.space(60)
        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        property real pressX: 0
        property real pressY: 0
        onPressed: function (mouse) { pressX = mouse.x; pressY = mouse.y }
        onPositionChanged: function (mouse) {
          if (pressed) win.moveBy(mouse.x - pressX, mouse.y - pressY)
        }
        onReleased: win.saveWindow(false)
      }

      ManagerView {
        id: managerView
        anchors.fill: parent
        svc: root
        visible: root.view === "manager"
      }

      InstallView {
        id: installView
        anchors.left: parent.left
        anchors.right: parent.right
        svc: root
        visible: root.view === "install"
      }

      // Resize handle in the manager's bottom-right corner: a small grip and a resize pointer.
      MouseArea {
        visible: root.view === "manager"
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: Style.space(22)
        height: Style.space(22)
        z: 10
        cursorShape: Qt.SizeFDiagCursor
        property real pressX: 0
        property real pressY: 0
        onPressed: function (mouse) { pressX = mouse.x; pressY = mouse.y }
        onPositionChanged: function (mouse) {
          if (pressed) win.resizeBy(mouse.x - pressX, mouse.y - pressY)
        }
        onReleased: win.saveWindow(true)
        onDoubleClicked: win.resetWindow()
        Repeater {
          model: [0, 1]
          Rectangle {
            required property int index
            width: Style.space(10) - index * Style.space(5)
            height: Math.max(1, Style.normalBorderWidth)
            radius: height / 2
            color: Util.alpha(Color.foreground, 0.30)
            rotation: -45
            x: parent.width - Style.space(14) + index * Style.space(5)
            y: parent.height - Style.space(9) - index * Style.space(5) + Style.space(1)
            transformOrigin: Item.Center
          }
        }
      }

      // Close button in the card's top-right corner, on every view.
      Button {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: Style.spacing.lg
        anchors.rightMargin: Style.spacing.lg
        z: 10
        iconText: ""
        tooltipText: "Close"
        onClicked: root.close()
      }

      // Drop an .AppImage anywhere on the card to install it.
      DropArea {
        anchors.fill: parent
        keys: ["text/uri-list"]
        onDropped: drop => {
          if (!drop.hasUrls || drop.urls.length === 0) return
          var path = root.toPath(drop.urls[0])
          if (/\.appimage$/i.test(path)) root.showInstall(path)
          else root.say("Only .AppImage files can be installed", true)
        }
      }
    }

    // ---- the settings window, over the manager ------------------------------------------
    // The manager stays where it is, dimmed; closing the settings brings it back.
    Rectangle {
      visible: root.settingsOverlay
      anchors.fill: frame
      radius: frame.radius
      color: Qt.rgba(0, 0, 0, 0.35)
      MouseArea { anchors.fill: parent; onClicked: root.closeOverlay() }
    }

    RectangularShadow {
      visible: setupFrame.visible
      anchors.fill: setupFrame
      radius: setupFrame.radius
      blur: root.shadow
      offset.y: Style.space(4)
      color: Qt.rgba(0, 0, 0, 0.6)
    }

    Rectangle {
      id: setupFrame
      visible: root.settingsOverlay
      anchors.centerIn: parent
      anchors.horizontalCenterOffset: win.sDragX
      anchors.verticalCenterOffset: win.sDragY
      width: win.sSizeW > 0 ? win.sSizeW : Style.space(760)
      height: win.sSizeH > 0 ? win.sSizeH : Math.min(setupView.implicitHeight, (win.screen ? win.screen.height : 900) - Style.space(80))
      radius: root.radius
      color: Color.menu.background
      border.width: Style.normalBorderWidth
      border.color: Util.alpha(Color.foreground, 0.14)
      focus: true
      Keys.onEscapePressed: root.closeOverlay()
      onVisibleChanged: if (visible) setupFrame.forceActiveFocus()

      // Swallow clicks so they do not reach the dismiss area behind the card.
      MouseArea { anchors.fill: parent }

      // Drag the top strip to move the window; declared before the content so its own
      // search box and buttons sit above it.
      MouseArea {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Style.space(60)
        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        property real pressX: 0
        property real pressY: 0
        onPressed: function (mouse) { pressX = mouse.x; pressY = mouse.y }
        onPositionChanged: function (mouse) {
          if (pressed) win.moveSetupBy(mouse.x - pressX, mouse.y - pressY)
        }
        onReleased: win.saveSetupWindow(false)
      }

      SetupView {
        id: setupView
        anchors.fill: parent
        svc: root
        visible: root.setupOpen
      }

      SettingsView {
        id: settingsView
        anchors.fill: parent
        svc: root
        visible: root.appSettingsOpen
      }

      // Resize handle in the bottom-right corner, as on the manager.
      MouseArea {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: Style.space(22)
        height: Style.space(22)
        z: 10
        cursorShape: Qt.SizeFDiagCursor
        property real pressX: 0
        property real pressY: 0
        onPressed: function (mouse) { pressX = mouse.x; pressY = mouse.y }
        onPositionChanged: function (mouse) {
          if (pressed) win.resizeSetupBy(mouse.x - pressX, mouse.y - pressY)
        }
        onReleased: win.saveSetupWindow(true)
        onDoubleClicked: win.resetSetupWindow()
        Repeater {
          model: [0, 1]
          Rectangle {
            required property int index
            width: Style.space(10) - index * Style.space(5)
            height: Math.max(1, Style.normalBorderWidth)
            radius: height / 2
            color: Util.alpha(Color.foreground, 0.30)
            rotation: -45
            x: parent.width - Style.space(14) + index * Style.space(5)
            y: parent.height - Style.space(9) - index * Style.space(5) + Style.space(1)
            transformOrigin: Item.Center
          }
        }
      }

      Button {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: Style.spacing.lg
        anchors.rightMargin: Style.spacing.lg
        z: 10
        iconText: "\uF00D"
        tooltipText: "Close"
        onClicked: root.closeOverlay()
      }
    }
  }
}
