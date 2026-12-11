# Custom Home: state machines

Last updated 10 December 2026, for Custom Home 0.4.0.

**Scope:** the launcher (`app/index.html`) and the TV-side scripts in `scripts/` that make it the home screen:
- `install-home-filter.sh` / `rollback-home-filter.sh` (the Home-button key filter)
- `customhome-autostart.sh` (the watcher)
- `setup-launcher.sh` (icon link and Luna permissions)

`lg-tidy.sh` and `cast-keepalive.sh` are separate tools and aren't covered.

**Tests:**
- `python3 tests/test_launcher.py`: 17 tests in Chromium against a fake TV
- `sh tests/test_scripts.sh`: 9 tests against a fake `luna-send`

Every bug below has a test that failed before its fix and passes after.

---

## Part 1: the machines

### M1. View (launcher)

`view` is `home` or `all`. On `home` the grid shows the visible pins, an All apps tile and the inputs. On `all` it shows every launch point plus LG Home, sorted by title.

| From | Event | To | Notes |
|---|---|---|---|
| home | OK on the All apps tile | all | scroll reset |
| all | Back | home | scroll reset |
| home | Back | home | swallowed on purpose: Home has nowhere to go back to |
| any | `webOSRelaunch` without `lgHome`, or becomes visible | home | `wake()` |
| any | app or input list update | same | `render()` rebuilds every tile |

**Invariants:**
- `tiles` always matches what's on screen.
- `selected` is a valid index into `tiles`, or `tiles` is empty.
- Focus is kept across a re-render by app ID (`lastFocusId[view]`), not by index.

### M2. OK press (launcher)

`press` is either `null` (idle) or `{id, source: key|pointer, timer, fired}`.

| From | Event | To | Action |
|---|---|---|---|
| idle | OK down (not an auto-repeat), or pointer down on a tile | pressing | remember the app's **ID**, start the 700 ms hold timer |
| pressing | OK up / pointer up on the same app's tile | idle | find the tile by ID now and open it; if it's gone, do nothing |
| pressing | hold timer fires | fired | open the menu for the app found by ID |
| fired | the release from the same source | idle | swallow it, so the menu stays open |
| pressing | pointer leaves the tile, pointer up elsewhere | idle | cancel: not a click and not a hold |
| pressing or fired | window blur, page hidden, `wake()` | idle | cancel, because the release will go to another app |
| any | a release from the other source | same | ignored |

**Invariants:**
- One press at a time.
- A press only ever acts on the app it started on.
- A press always ends, either released or cancelled, so OK can't get stuck.

### M3. Hold menu (launcher)

`menuOpen` with `menuActions`. On `all` the menu offers Add or Remove. On `home` it offers Move left, Move right and Remove, worked out over the *visible* pins. Every menu ends with Cancel.

| From | Event | To |
|---|---|---|
| closed | press fires on an app tile (not an input, not All apps) | open |
| open | Up/Down | open, moving the highlight |
| open | OK (while no press is active) | closed, then the action runs, pins are saved and the screen redraws |
| open | Back | closed |
| open | `wake()` | closed |

### M4. Launch (launcher)

`busy` is true from a launch request until LG replies, or until a 3-second safety timer runs out.

| From | Event | To | Action |
|---|---|---|---|
| idle | open an app | busy | `launch` request |
| busy | reply OK | idle | close Home, unless the app was LG Home (LG Home has to run alongside it) |
| busy | reply failed | idle | **Home stays up** and shows "Couldn't open X: reason" |
| busy | 3 s with no reply | idle | |
| busy | open another app | busy | ignored |

**Invariant:** Home only closes once LG has accepted the launch.

### M5. App and input lists (launcher)

Each list is one Luna subscription: `listLaunchPoints` for apps, `getAllInputStatus` for inputs.

| From | Event | To | Action |
|---|---|---|---|
| not loaded | full list arrives | loaded | build, redraw, clear any list error, reset the retry wait |
| loaded | change: added, updated or removed | loaded | patch, redraw |
| not loaded | error | retrying | show the error with "Retrying…" (apps only), retry after the wait |
| loaded | error (subscription dropped) | retrying | keep the current list, retry quietly |
| retrying | retry timer | subscribing | new subscription; the wait doubles from 3 s up to 30 s |

**Invariant:** a failed or dropped subscription is always followed by a retry, so the lists recover without restarting Home.

### M6. Pins (launcher)

`pins` is an ordered list of app IDs, kept in `localStorage`. It starts with Kipper, Crunchyroll, YouTube and Homebrew Channel.

- **Visible pins** are pins whose app exists, as a launch point or as LG Home. Before the app list has loaded, every pin counts as visible.
- A pin for an app that's gone is kept, hidden, and comes back if the app does.
- **Invariants:** no duplicates; Move left and Move right swap with the neighbouring *visible* pin; LG Home can be pinned and shows on Home.

### M7. Launch parameters (launcher)

`{"lgHome": true}` arrives either at a cold start (`PalmSystem.launchParams`) or on a relaunch (`webOSRelaunch` detail). Either way the launcher opens LG Home itself, so LG's launch log names Custom Home as the caller. Any other parameters mean an ordinary Home press, and lead to `wake()`.

### M8. The Home-button filter (surface-manager)

`customHomePressedAt` is 0 (idle) or the time the key went down. Only `Qt.Key_Super_L` (Home) is handled; every other key carries on down LG's chain.

| From | Event | To | Action |
|---|---|---|---|
| idle | Home down | down | note the time; accept the key |
| down | Home down, auto-repeat | down | accept; the clock isn't restarted |
| down | Home up after less than 1.5 s | idle | open Custom Home with `{activateType: home}` |
| down | Home up after 1.5 s or more | idle | open Custom Home with `{lgHome: true}` |
| any | an exception | same | pass the key back to LG (`NextPolicy`) |

**Install states:** not installed → installed. The install script refuses to run unless there's exactly one `handleSystemKeys` filter and ours isn't already there. Its backup is taken once and never overwritten. Rollback puts the chain back first and only then deletes the filter file, so the chain never points at a missing file.

### M9. The watcher at power-on (`customhome-autostart.sh`)

The power state is polled every second and read as `Active`, `Active Standby`, `Suspend` or `Screen Off`. A change from anything else to `Active` is a power-on, and starts `take_over`. Its mode is `boot` for the first power-on after a real boot and `wake` after that.

`take_over` runs for up to WINDOW seconds (45 on the TV) and acts on whatever is in front:

| What's in front | Action |
|---|---|
| LG Home or Live TV | open Custom Home, then watch 8 more seconds in case LG Home comes back |
| Custom Home, and we haven't opened it | done |
| nothing yet | keep waiting |
| anything else, in boot mode, before we've opened Custom Home | open Custom Home |
| anything else, otherwise | leave it ("woke to X"); done |
| Custom Home fails to open | log it; done |

### M10. The watcher, the rest of the time

While the TV is `Active` and LG Home is in front:
- `allowed = 1` if LG's launch log names Custom Home as the caller of the latest LG Home launch. Then it's left alone until something else comes to the front.
- Otherwise it's swapped for Custom Home. If that fails, the watcher logs it and waits 30 seconds.

`allowed` resets as soon as anything other than LG Home is in front.

### M11. Icon link and permissions

- `root → /` inside Custom Home's app folder is what lets it show other apps' icons. Reinstalling the IPK deletes the folder, link included. The watcher now checks for the link before every launch it makes and puts it back if it's missing.
- The Luna permissions file is written by `setup-launcher.sh`, which keeps the original as `.orig`.

---

## Part 2: what was wrong

Each finding was confirmed by a test that failed before the fix. "Reached by" is the real-world path to the bug.

| ID | Finding | Reached by | Evidence |
|---|---|---|---|
| PRESS-1a | Release opens the **wrong app** | An app is installed, updated or removed, or an input changes state (a console turning on), during a press. `render()` rebuilds `tiles`, and the press only remembered an index (`pressIdx`). | `press_release_after_list_refresh_launches_the_same_app`: pressed Kipper, launched Homebrew Channel |
| PRESS-1b | Hold menu for the **wrong app** | Same, during a hold | `hold_menu_after_list_refresh_is_for_the_same_app`: menu titled Homebrew Channel |
| PRESS-1c | Pointer press **opens the menu** after the pointer has left the tile, and swallows the next OK | Magic Remote: press on a tile, release elsewhere. The release handler sat on the tile itself, so the timer still fired and `pressTimer` stayed set. | `pointer_release_off_the_tile_does_not_wedge_ok` |
| PRESS-1d | **OK dead for one press** after Home goes to the back mid-press | Hold OK while something else takes the screen. The release goes to the other app, so `pressTimer` is never cleared. | `ok_works_after_hiding_mid_press`, with a control showing the same synthetic press works when nothing is stuck |
| LAUNCH-1 | A refused launch **closes Home** and the error is never seen | Opening a locked app from All apps (`lg-tidy.sh` locks 37, and they still appear). Home called `window.close()` before the launch request. | `failed_launch_keeps_home_and_shows_error` |
| DATA-1a | App list **never loads** if the first request fails | Home opened at boot before LG's app manager is ready (the watcher opens it at boot). There was no retry. | `app_list_failure_at_boot_is_retried` |
| DATA-1b | Inputs row **never appears** if the first request fails | Same, for the input service. The error was ignored. | `inputs_failure_at_boot_is_retried` |
| DATA-1c | App list **goes stale** after the subscription drops | LG's app manager restarting (Chris Titus's notes record this happening) | `dropped_app_subscription_is_renewed` |
| ICON-1 | **Letters instead of icons** after a reinstall | Reinstalling the IPK wipes the `root` link. This happened on your TV: `ls` showed no link until `setup-launcher.sh` was run again. | your `ls` output; `watcher_restores_missing_icon_link`, which also fails on the old watcher |
| WATCH-2 | Watcher **hammers LG** every ~3 s when Custom Home can't open | Custom Home uninstalled or broken while the watcher still runs | `watcher_backs_off_when_launch_fails`: the old watcher made 4 attempts in 10 s |
| PIN-1a | **Pinning LG Home does nothing** | Add to Home on the LG Home tile. `pinnedItems()` only looked in `apps`, and LG Home isn't a launch point. | `pinning_lg_home_shows_it_on_home` |
| PIN-1b | **Move left/right does nothing** visible | A pin for an app that's gone sits next to the app being moved. The positions counted hidden pins. | `move_left_is_not_offered_past_a_hidden_pin` |
| UI-1 | Focused tile on the **top row of All apps is clipped** | Any focus on the first row: the 8% scale plus the 5px ring went 12px past the top edge | `ui_focused_top_row_is_not_clipped`: 12px over |

### Suspected, not confirmed (no fix made)

- **WATCH-3: LG's log written late.** If PmLog wrote the "LG Home launched by Custom Home" line after LG Home was already in front, the watcher would read the *previous* launch and swap away an LG Home you'd asked for. This hasn't been seen. The line is logged when the launch begins, before the app reaches the front. If holding Home ever bounces straight back to Custom Home, this is the first suspect. The fix would be to read the log again after a second before swapping.
- **FILTER-1: a release with no press.** If LG's screensaver filter, which runs before ours, takes the Home press to dismiss the screensaver but lets the release through, our filter opens Custom Home. That's arguably right, since Home was pressed. It can't be confirmed without LG's `systemUi.js` source.
- **LAUNCH-1 on the real TV.** Chris Titus closed his launcher *before* launching, noting that webOS can otherwise bring Home back over the app. Closing on the success reply should still be early enough, but that's only checked against the fake TV. If an app now opens with Custom Home on top of it, this is why.

---

## Part 3: issues, by impact

| Issue | Priority | Covers | Status |
|---|---|---|---|
| **1. OK press acts on the wrong app or gets stuck.** The press is now keyed by app ID, cancelled on blur, hide and wake, and the pointer has to release on the same tile. | High | PRESS-1a–d | Fixed in 0.4.0, 4 tests |
| **2. A failed launch takes Home down and hides the error.** Home now closes on the success reply only. | High | LAUNCH-1 | Fixed in 0.4.0, 2 tests, needs a check on the TV (see above) |
| **3. The app and input lists don't recover.** Failed and dropped subscriptions are retried, waiting 3–30 s. | Medium | DATA-1a–c | Fixed in 0.4.0, 3 tests |
| **4. Watcher robustness.** It repairs the icon link before each launch, and backs off for 30 s when a launch fails. | Medium | ICON-1, WATCH-2 | Fixed in the watcher, 2 tests |
| **5. Pins.** LG Home is a real item, and moves count only visible pins. | Low | PIN-1a–b | Fixed in 0.4.0, 2 tests |
| **6. Top-row clipping.** The scrolling area has room above the first row. | Low (looks) | UI-1 | Fixed in 0.4.0, 1 test |

Guard tests for behaviour that already worked and that these fixes touched:
- hold-Home at a cold start and on a relaunch
- the LG Home tile
- adding and removing a pin
- Back from All apps
- the filter's JS (short press, hold, auto-repeat, errors)
- filter install and rollback round trip
- the watcher's boot, console-wake, back-out and hold-Home cases
