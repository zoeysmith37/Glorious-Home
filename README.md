# Glorious Home

A no-nonsense home screen for rooted LG webOS 24 tellies. It comes with the scripts that make it the TV's proper home screen and clear out a good chunk of LG's bloat.

- **Custom Home** (`app/`) shows your pinned apps and inputs, with their real names and icons pulled from the TV. There's an All apps screen and not an advert in sight. Hold OK on an app to pin it, move it or remove it.
- **The Home button** takes you to Custom Home. Hold it for a second and a half if you want LG's Home instead.
- **Switching on and backing out of apps** both land you on Custom Home as well.

It's been tested on an LG OLED55B36LA running webOS 24, rooted with the Homebrew Channel.

> These scripts run as root and change how your TV behaves. Every one of them can be undone and none of them touches the TV's system partitions. Have a read through them before you run them.

## What's in here

| Path | What it does |
|---|---|
| `app/` | Custom Home itself, a web app (`org.glorious.home`) |
| `scripts/setup-launcher.sh` | Gives Custom Home its icon link and Luna permissions. Run it after every install. |
| `scripts/install-home-filter.sh` | Points the Home button at Custom Home, using a key filter in LG's window manager |
| `scripts/rollback-home-filter.sh` | Puts the Home button back exactly as LG had it |
| `scripts/customhome-autostart.sh` | The watcher. Brings up Custom Home at switch-on and whenever LG Home shows up uninvited. |
| `scripts/lg-tidy.sh` | Optional. Turns off the ad and promo settings, locks LG apps you don't use and stops services you don't need. |
| `scripts/cast-keepalive.sh` | Optional. Keeps Chromecast built-in working while LG's servers are blocked. |
| `docs/STATE-MACHINES.md` | How it all fits together, plus the bugs found and fixed |

## Installing

Grab `org.glorious.home_<version>_all.ipk` and `glorious-home-scripts_<version>.tar.gz` from the [latest release](../../releases/latest). Swap `TV` for your telly's IP address in the commands below.

1. Install the IPK with webOS Dev Manager or `ares-install`.
2. Copy the scripts across and unpack them:
   ```sh
   scp -O glorious-home-scripts_*.tar.gz root@TV:/home/root/
   ssh root@TV 'mkdir -p /home/root/glorious-home && tar -xzf /home/root/glorious-home-scripts_*.tar.gz -C /home/root/glorious-home'
   ```
3. Then on the TV:
   ```sh
   cd /home/root/glorious-home
   sh setup-launcher.sh
   sh install-home-filter.sh org.glorious.home
   sh customhome-autostart.sh install
   ```
4. Press Home.

If you want the optional extras:

```sh
sh lg-tidy.sh apply             # check its lists first, it locks Live TV, AirPlay, voice and more
sh cast-keepalive.sh install    # only needed if you've blocked lgtvsdp.com and still want Cast
```

### Updating

Install the new IPK, then run `sh setup-launcher.sh` again. Installing wipes the icon link, though the watcher will also put it back next time it opens Custom Home. If a release changes one of the scripts, remove or roll back the old one before installing the new one.

### Getting rid of it all

```sh
sh /home/root/glorious-home/rollback-home-filter.sh
sh /var/lib/customhome/autostart.sh remove
sh /var/lib/lg-tidy/lg-tidy.sh restore
sh /var/lib/cast-keepalive/cast-keepalive.sh remove
```

Then uninstall Custom Home with Dev Manager and you're back to stock.

## Working on it

```sh
pip install playwright && python -m playwright install chromium
python3 tests/test_launcher.py     # the launcher in Chromium, against a pretend TV
sh tests/test_scripts.sh           # the scripts, against a pretend luna-send (the filter test needs node)
sh tools/build.sh                  # builds build/org.glorious.home_<version>_all.ipk (needs @webos-tools/cli)
```

GitHub Actions runs the tests and does a build on every push and pull request.

To put out a release:
1. Bump `version` in `app/appinfo.json`.
2. Add a section for it to `CHANGELOG.md`.
3. Merge to `main`.
4. Push a tag to match, such as `git tag v0.5.0` then `git push origin v0.5.0`.

The workflow then publishes the release with the IPK, the scripts, SHA-256 checksums and a Homebrew Channel manifest. It won't publish if the tag and the version don't match.
