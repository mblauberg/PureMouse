# Troubleshooting

Inside the app, the command-line tool is `/Applications/PureMouse.app/Contents/MacOS/puremouse`;
the examples below call it `puremouse`.

## First checks

- **Logs** are in `~/Library/Logs/PureMouse.log`. The first line of each start shows the macOS
  version. Past 1 MiB the log moves to `PureMouse.log.1`, replacing the previous one, and a new
  log starts, so older lines may be there. Run from a terminal, PureMouse prints there instead.
  The menu bar app keeps no log; an old `PureMouse Menu.log` can be deleted.
- **Wheels stay native and buttons do nothing:** a permission is missing. Settings › General and
  the log say which. PureMouse restarts itself once it is granted;
  `launchctl kickstart -k gui/$UID/io.github.mblauberg.puremouse` forces a restart.
- **Buttons or wheels misbehave, or settings do not stick:** see [Logi Options+](#logi-options).
- **Wheels silent after a crash:** if PureMouse is killed outright it cannot restore the mouse, so
  with smooth scrolling on the wheels stay silent until it restarts a few seconds later. Turning
  the mouse off and on also resets it.
- **Scrolling and buttons do nothing on another Mac (Universal Control):** PureMouse hands the
  mouse back to macOS while the pointer is on another Mac, so it works there as it does without
  PureMouse; the log says "pointer moved to another Mac" at each crossing and the menu shows "On
  another Mac". If neither happens, check that `universalControl.handOff` is not false. After a
  macOS upgrade the notification it relies on may have changed: see
  [After a macOS upgrade](#after-a-macos-upgrade). Actions bound to buttons (back and forward in
  Safari, for example) do not apply on the other Mac; it gets the buttons' native behaviour.
- **A `run` action does nothing:** its output is discarded, and the log only says it failed and
  with which exit status. Redirect its output to a file to see why, for example
  `{"run": "my-script >> /tmp/my-script.log 2>&1"}`.
- **An `applescript` (Run Script) action does nothing:** its output is discarded, and the log
  says `applescript "…" exited 1` when the script stopped with an error. A line that ends "not
  allowed to control another app (Privacy & Security › Automation)" means macOS refused it: turn
  the app on under PureMouse in System Settings › Privacy & Security › Automation, or, if PureMouse
  is not listed, run `tccutil reset AppleEvents io.github.mblauberg.puremouse` and press the button
  again so macOS asks. `osascript -e '<script>'` in Terminal shows osascript's own message (it asks
  for Terminal, not PureMouse).
- **An `open` action does nothing:** the log says `open "…" exited 1` when no app has that bundle ID
  or the file is gone. `puremouse app` prints the bundle IDs of the apps PureMouse sees, and
  `open -b <bundle ID>` in Terminal shows `open`'s own message.
- **A `runShortcut` action does nothing:** the log says `runShortcut "…" exited 1` when no Shortcut
  has that name, which must match the Shortcuts app exactly, or when the Shortcut stopped with an
  error. `shortcuts run "<name>"` in Terminal shows the Shortcuts tool's own message, and
  `shortcuts list` prints the names.
- **A `text` (Insert Text) action types nothing, or the wrong thing:** it posts keyboard events, so
  it needs Accessibility, and without it the button stays native. macOS blocks synthetic typing
  while a password field has focus (secure input). A few apps, remote desktops and games ignore
  typed text that arrives at once. Line breaks press Return and tabs press Tab, which an app may
  treat as send or next field.
- **A `menu` (Menu Item) action does nothing:** it chooses the item in whichever app is in front
  when the button is pressed, so it is best set in that app's entry. The log says which title it
  stopped at: `menu "Format > Font > Bold": no "Font" in "Format"` when that menu has no such title
  (check the spelling and that the app shows it now; an item such as Show Sidebar may read Hide
  Sidebar), `"Bold" is disabled` when the item is dimmed, and `the app did not answer` when the app
  was busy for more than a second. Case and the spaces around a title do not matter, and `...`
  matches `…`. It needs Accessibility, and without it the button stays native; a line ending
  "Accessibility not allowed" means the permission was turned off after PureMouse started. A few
  apps build a menu only as it opens, and their items cannot be found until then.
- **A setting has no effect:** check the menu for a config error. A file that does not load leaves
  the previous settings in effect, and the error names the field.

## Logi Options+

Logi Options+ and PureMouse both take over the mouse's buttons and wheels, and only one can hold
them at a time. When PureMouse sees Options+ running, the menu, the Settings banner and General say
so, and the log names the process. PureMouse looks again after the Mac wakes, when the config
reloads, when Settings opens and when you use the menu bar app, so the notice goes away by itself
once Options+ has quit, and comes back if it starts again.

1. **Quit Logi Options+** (in the notice or the menu) asks the app to quit, as its own Quit item
   would. It does not force anything, and PureMouse never starts it.
2. Options+ starts again at login and restarts its background agent unless you remove its login item.
   **Open Login Items Settings…** opens System Settings › General › Login Items; under "Allow in the
   Background" turn off Logi Options+ (its agent is `com.logi.cp-dev-mgr`). It may also be listed
   under "Open at Login".
3. To remove Options+ for good, run Logitech's uninstaller (the Logi Options+ installer app, or
   Uninstall in its own menu). Dragging the app to the Bin leaves the agent and the login item behind.

PureMouse can read only your own processes' names, so an Options+ updater running as root goes
unseen.

## Permissions

What Accessibility and Input Monitoring are used for is in [Privacy](privacy.md#permissions).

macOS applies a grant only to processes started after it, so PureMouse checks in the background
and restarts itself once a grant arrives. It checks only for a permission it needs now (Input
Monitoring only with a Bluetooth mouse), and for ten minutes at a time: after it starts, the Mac
wakes, the config changes or something is changed from the menu bar app. If a grant goes unnoticed,
any of those picks it up.

A `menu` action uses Accessibility, the permission PureMouse already asks for, to reach the front
app's menu bar; it asks for nothing more.

An `applescript` action that controls another app needs Automation, which macOS asks for the
first time the script runs and lists under PureMouse in Privacy & Security › Automation. It is
separate from Accessibility and Input Monitoring, and PureMouse does not check for it.

Grants are tied to the app's signature. Every release is signed with the same certificate, so an
update keeps them; a build signed by anything else (including an ad-hoc build) has to be granted
again.

## Opening a blocked app

PureMouse is not notarised, so macOS blocks its first launch. Either clear the quarantine flag
**before** opening it:

```sh
xattr -dr com.apple.quarantine /Applications/PureMouse.app
```

or open it, dismiss the warning and choose **Open Anyway** in System Settings › Privacy & Security.
Once macOS has shown that warning, it keeps blocking PureMouse until you answer it, even if you
clear the flag afterwards.

## Starting and stopping

| Command | Effect |
|---|---|
| `puremouse register` | Adds the login items and starts PureMouse (what opening the app does) |
| `puremouse stop` | Stops PureMouse and the menu bar icon until the next login (**Quit PureMouse**) |
| `puremouse start` | Starts PureMouse and the menu bar app again after `stop`, without changing whether they start at login |
| `puremouse login on` / `off` | Starts PureMouse at login, or not, without starting or stopping it now. With login off it keeps running until you run `stop` or log out |
| `puremouse login-status` | Prints whether PureMouse and the menu bar icon start at login, as JSON |
| `puremouse unregister` | Stops both and removes the login items. Your config is kept |
| `puremouse menu off` / `on` | Hides or shows the menu bar icon. PureMouse keeps working without it, and so do low battery notifications and update checks (the menu bar app runs on without the icon) |

## Inspecting a mouse

`puremouse probe` lists every HID++ device with its features and current settings. It only reads, so
it is safe to run at any time. Please attach its output to an issue if a mouse does not work. For a mouse
other than the MX Master 3S, include the model, connection type (Bluetooth, Bolt or Unifying), and the log's
adoption line, which includes the mouse's product ID, and its `configured; features(PureMouse)=`
line, which lists the features PureMouse resolved once the settings were applied. The probe includes
the complete feature table, SmartShift Enhanced state, legacy battery state and haptic capabilities.
Move the mouse first so it is awake. The command does not play effects or change settings.

For button-level detail, stop PureMouse with `puremouse stop`, run `puremouse --verbose run` in a
terminal, then start it again with `puremouse start`. This leaves Open at login as it was. A
terminal-run PureMouse uses the terminal's permissions.

## After a macOS upgrade

A few actions rely on undocumented macOS interfaces, which a major release can change without
notice. To check every action, press each button, or run `puremouse action <name>` from a terminal
that has Accessibility.

| Interface | Used by | If it stops working, bind instead |
|---|---|---|
| Dock notifications | `missionControl`, `appExpose`, `showDesktop`, `launchpad` | `{"keys": "ctrl+up"}`, `{"keys": "ctrl+down"}`, `{"keys": "f11"}` (the default shortcuts) |
| Navigation-swipe event fields | `navigateBack`, `navigateForward` | `{"keys": "cmd+["}`, `{"keys": "cmd+]"}` (most apps) |
| `CVDisplayLink` (deprecated since macOS 15) | Smooth-scroll frame timing | Nothing: scrolling continues, unsmoothed |
| `IOHIDPostEvent` (deprecated since macOS 11) | `volumeUp`, `volumeDown`, `mute`, `brightnessUp`, `brightnessDown`, `playPause`, `nextTrack`, `previousTrack` | `{"run": "osascript -e 'set volume output volume (output volume of (get volume settings) + 6)'"}` and similar |
| Symbolic hot key lookup | `spaceLeft`, `spaceRight` (your own shortcut) | Falls back to Ctrl+Left/Right by itself |
| Front process lookup | Per-app button settings | Falls back to the app owning the frontmost window by itself |
| Universal Control input-state notification | Handing the mouse back while the pointer is on another Mac | Pause PureMouse from the menu while using the other Mac |

The menu bar app also relies on an undocumented allocator setting, `MallocSpaceEfficient`, that keeps
about 6 MB off its footprint. If a macOS release ignores it the app still works but uses more
memory; run `./scripts/measure-menu.sh` on a spare Mac after the upgrade (`docs/development.md`,
"Footprint rig") and compare with `scripts/measure-menu.budgets`.

The Dock notifications fail silently: `CoreDockSendNotification` returns 0 even for a name the Dock
does not know, so pressing the button is the only check. The symbolic hot key lookup
(`CGSGetSymbolicHotKeyValue`) only reads your Spaces shortcuts, and media keys post through
`IOHIDPostEvent`, looked up with `dlsym` because it is deprecated (`AuxKey`).

macOS 27 stopped honouring the event fields for three-finger Dock swipes. PureMouse does not use
them, and navigation swipes still work on macOS 27.
