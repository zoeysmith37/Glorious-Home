# Changelog

## 0.4.0 (11 December 2026)

Fixes from the state-machine audit; details in `docs/STATE-MACHINES.md`.

- OK opens the app you pressed, even if the app or input list changes mid-press
- The hold menu is always for the app you held
- Magic Remote: letting go off the tile no longer opens the hold menu or swallows the next OK
- OK no longer stops responding after Home goes to the back mid-press
- A failed launch (a locked app, say) keeps Home up and shows why
- The app list and inputs retry if they fail at boot or drop later
- Pinning LG Home works, and Move left/right skip apps that have gone
- The focused tile on the top row of All apps is no longer clipped
- Watcher: restores the icon link after a reinstall, and backs off if Home won't open
- Tests: 17 launcher tests and 9 script tests

## 0.3.0

- Backing out of an app lands on Custom Home rather than LG Home
- Holding Home opens LG Home through Custom Home; LG Home tile in All apps

## 0.2.0

- Real app names and icons from the TV, an All apps screen, pinning and reordering

## 0.1.0

- First test launcher
