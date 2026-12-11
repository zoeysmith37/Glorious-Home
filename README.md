# Glorious Home

A plain home screen for rooted LG webOS 24 TVs, plus the scripts that make it the TV's real home screen and clear out LG's bloat.

- **Custom Home** (`app/`): your pinned apps and inputs, with real names and icons read from the TV, an All apps screen, and no adverts. Hold OK on an app to pin, move or remove it.
- **The Home button** goes to Custom Home. Hold it for 1.5 seconds to get LG's Home.
- **Power-on and backing out of apps** land on Custom Home too.

Tested on an LG OLED55B36LA on webOS 24, rooted with the Homebrew Channel.

> These scripts change how your TV behaves, as root. Every one of them can be undone, and none of them writes to the TV's system partitions. Read them before running them.

## What's in it

| Path | What it does |
|---|---|
| `app/` | Custom Home itself, a web app (`org.glorious.home`) |
| `scripts/setup-launcher.sh` | Gives Custom Home its icon link and Luna permissions. Run after every install. |
| `scripts/install-home-filter.sh` | Routes the Home button to Custom Home (a surface-manager key filter) |
| `scripts/rollback-home-filter.sh` | Puts the Home button back exactly as LG had it |
| `scripts/customhome-autostart.sh` | The watcher: Custom Home at power-on, and whenever LG Home turns up uninvited |
| `scripts/lg-tidy.sh` | Optional. Ad and promo settings off, unused LG apps locked, unneeded services stopped |
| `scripts/cast-keepalive.sh` | Optional. Keeps Chromecast built-in working with LG's servers blocked |
| `docs/STATE-MACHINES.md` | How it all works: states, rules, known bugs and fixes |

## Installing

Get `org.glorious.home_<version>_all.ipk` and `glorious-home-scripts_<version>.tar.gz` from the [latest release](../../releases/latest). Use your TV's IP address in place of `TV`.

1. Install the IPK with webOS Dev Manager (or `ares-install`).
2. Copy the scripts over and unpack them:
   ```sh
   scp -O glorious-home-scripts_*.tar.gz root@TV:/home/root/
   ssh root@TV 'mkdir -p /home/root/glorious-home && tar -xzf /home/root/glorious-home-scripts_*.tar.gz -C /home/root/glorious-home'
   ```
3. On the TV:
   ```sh
   cd /home/root/glorious-home
   sh setup-launcher.sh
   sh install-home-filter.sh org.glorious.home
   sh customhome-autostart.sh install
   ```
4. Press Home.

Optional extras, if you want them:

```sh
sh lg-tidy.sh apply             # edit its lists first: it locks Live TV, AirPlay, voice and more
sh cast-keepalive.sh install    # if you've blocked lgtvsdp.com and want Cast to work
```

### Updating

Install the new IPK, then run `sh setup-launcher.sh` again, because installing wipes the icon link. The watcher also puts the link back the next time it opens Custom Home. If a release changes a script, `remove` or roll back the old one, then install the new one.

### Undoing everything

```sh
sh /home/root/glorious-home/rollback-home-filter.sh
sh /var/lib/customhome/autostart.sh remove
sh /var/lib/lg-tidy/lg-tidy.sh restore
sh /var/lib/cast-keepalive/cast-keepalive.sh remove
```

Then uninstall Custom Home with Dev Manager.

## Developing

```sh
pip install playwright && python -m playwright install chromium
python3 tests/test_launcher.py     # the launcher in Chromium, against a fake TV
sh tests/test_scripts.sh           # the scripts, against a fake luna-send (needs node for the filter test)
sh tools/build.sh                  # build/org.glorious.home_<version>_all.ipk (needs @webos-tools/cli)
```

GitHub Actions runs the tests and builds on every push and pull request.

**Releasing:**
1. Bump `version` in `app/appinfo.json`.
2. Add a `CHANGELOG.md` section for the new version.
3. Merge to `main`.
4. Push a matching tag, for example `git tag v0.5.0 && git push origin v0.5.0`.

The workflow publishes a release with the IPK, the scripts, SHA-256 checksums and a Homebrew Channel manifest. It refuses to publish if the tag and the version don't match.
