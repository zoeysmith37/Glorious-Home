"""Regression tests for Custom Home (app/index.html) in a real Chromium with a fake TV.
Run: python3 tests/test_launcher.py"""
import asyncio, sys, tempfile, traceback
from playwright.async_api import async_playwright
from harness import open_app

TESTS = []
def test(fn): TESTS.append(fn); return fn

async def to_all_apps(pg):
    await pg.evaluate("[...document.querySelectorAll('.tile')].find(t=>t.querySelector('.name').textContent==='All apps').dispatchEvent(new MouseEvent('mouseover'))")
    await pg.keyboard.press('Enter'); await pg.wait_for_timeout(100)

async def focus_named(pg, name):
    await pg.evaluate("n => [...document.querySelectorAll('.tile')].find(t=>t.querySelector('.name').textContent===n).dispatchEvent(new MouseEvent('mouseover'))", name)

async def selected(pg):
    return await pg.evaluate("document.querySelector('.tile.selected .name').textContent")

@test
async def ui_focused_top_row_is_not_clipped(b, tmp):
    """UI-1: in All apps, the focused tile on the top row (scaled + 5px ring) stays inside the scroller."""
    pg = await open_app(b, tmp)
    await to_all_apps(pg)
    await pg.wait_for_timeout(250)  # let the scale transition finish
    over = await pg.evaluate("""() => {
        const art = document.querySelector('.tile.selected .art').getBoundingClientRect();
        const box = document.getElementById('scroller').getBoundingClientRect();
        return Math.round(box.top - (art.top - 5));   // ring is 5px outside the art
    }""")
    assert over <= 0, f"focused tile pokes {over}px above the scroller's top edge"

# ---------- PRESS-1: the OK press must act on the tile it started on ----------
@test
async def press_release_after_list_refresh_launches_the_same_app(b, tmp):
    """A list update during a press rebuilds the tiles; release must still open the app pressed."""
    pg = await open_app(b, tmp)
    await to_all_apps(pg)
    await focus_named(pg, 'Kipper')
    await pg.keyboard.down('Enter')
    # a new app arrives mid-press and sorts in front of Kipper, shifting every index after it
    await pg.evaluate("""__tv.push('list', {returnValue: true, change: 'added', id: 'aa.new', title: 'Aardvark', iconColor: '#000'})""")
    await pg.wait_for_timeout(50)
    await pg.keyboard.up('Enter'); await pg.wait_for_timeout(100)
    launched = await pg.evaluate("__tv.launched")
    assert launched == ['org.kipper.tv'], f"pressed Kipper but launched {launched}"

@test
async def hold_menu_after_list_refresh_is_for_the_same_app(b, tmp):
    pg = await open_app(b, tmp)
    await to_all_apps(pg)
    await focus_named(pg, 'Kipper')
    await pg.keyboard.down('Enter')
    await pg.evaluate("""__tv.push('list', {returnValue: true, change: 'added', id: 'aa.new', title: 'Aardvark', iconColor: '#000'})""")
    await pg.wait_for_timeout(900)
    title = await pg.evaluate("document.getElementById('menu-title').textContent")
    await pg.keyboard.up('Enter')
    assert title == 'Kipper', f"held Kipper but the menu is for {title!r}"

@test
async def pointer_release_off_the_tile_does_not_wedge_ok(b, tmp):
    """Magic Remote: press on a tile, release elsewhere. The next OK press must still work."""
    pg = await open_app(b, tmp)
    await focus_named(pg, 'Kipper')
    await pg.evaluate("document.querySelector('.tile.selected').dispatchEvent(new MouseEvent('mousedown', {bubbles: true}))")
    await pg.evaluate("document.body.dispatchEvent(new MouseEvent('mouseup', {bubbles: true}))")
    await pg.wait_for_timeout(900)   # long enough for the hold timer
    await pg.evaluate("__tv.launched = []")
    menu_open = await pg.evaluate("document.getElementById('menu').className === 'open'")
    if menu_open:
        await pg.keyboard.press('Escape')
    await focus_named(pg, 'YouTube')
    await pg.keyboard.press('Enter'); await pg.wait_for_timeout(100)
    launched = await pg.evaluate("__tv.launched")
    assert not menu_open, "releasing off the tile still opened the hold menu"
    assert launched == ['youtube.leanback.v4'], f"next OK press launched {launched}"

@test
async def ok_works_after_hiding_mid_press(b, tmp):
    """OK held when the app is sent to the back (keyup goes elsewhere): OK must work when it returns."""
    pg = await open_app(b, tmp)
    await focus_named(pg, 'Kipper')
    await pg.keyboard.down('Enter')            # keyup never arrives here
    await pg.evaluate("Object.defineProperty(document, 'hidden', {value: true, configurable: true}); document.dispatchEvent(new Event('visibilitychange'))")
    await pg.wait_for_timeout(900)
    await pg.evaluate("Object.defineProperty(document, 'hidden', {value: false, configurable: true}); document.dispatchEvent(new Event('visibilitychange'))")
    await pg.evaluate("__tv.launched = []")
    await focus_named(pg, 'YouTube')
    # the release went to whatever was in front, not to us; send the next press with the
    # raw events so Playwright's own key state doesn't invent a release
    await pg.evaluate("""for (const t of ['keydown','keyup']) {
        const e = new KeyboardEvent(t, {key: 'Enter', bubbles: true});
        Object.defineProperty(e, 'keyCode', {get: () => 13});
        document.dispatchEvent(e);
    }""")
    await pg.wait_for_timeout(100)
    launched = await pg.evaluate("__tv.launched")
    assert launched == ['youtube.leanback.v4'], f"after coming back, OK launched {launched}"

# ---------- LAUNCH-1: a failed launch must leave Home up and say why ----------
@test
async def failed_launch_keeps_home_and_shows_error(b, tmp):
    pg = await open_app(b, tmp)
    await pg.evaluate("__tv.launchReply = {returnValue: false, errorCode: -102, errorText: 'app is locked'}")
    await focus_named(pg, 'Kipper')
    await pg.keyboard.press('Enter'); await pg.wait_for_timeout(150)
    closed = await pg.evaluate("__tv.closed")
    status = await pg.evaluate("document.getElementById('status').textContent")
    assert closed == 0, "Home closed itself even though the launch failed"
    assert 'app is locked' in status, f"status shows {status!r}"

@test
async def successful_launch_still_closes_home(b, tmp):
    pg = await open_app(b, tmp)
    await focus_named(pg, 'Kipper')
    await pg.keyboard.press('Enter'); await pg.wait_for_timeout(150)
    assert await pg.evaluate("__tv.closed") == 1, "Home didn't close after a successful launch"
    assert await pg.evaluate("__tv.launched") == ['org.kipper.tv']

# ---------- DATA-1: a failed or dropped app/input list must be retried ----------
@test
async def app_list_failure_at_boot_is_retried(b, tmp):
    pg = await open_app(b, tmp, list_reply={'returnValue': False, 'errorText': 'Service does not exist'})
    await pg.evaluate("__tv.listReply = {returnValue: true, launchPoints: [{id: 'org.kipper.tv', title: 'Kipper'}]}")
    await pg.wait_for_timeout(4500)
    names = await pg.evaluate("[...document.querySelectorAll('.tile .name')].map(e=>e.textContent)")
    status = await pg.evaluate("document.getElementById('status').textContent")
    assert 'Kipper' in names and 'org.kipper.tv' not in names, f"app list never reloaded: {names}"
    assert status == '', f"stale error still shown: {status!r}"

@test
async def inputs_failure_at_boot_is_retried(b, tmp):
    pg = await open_app(b, tmp, inputs_reply={'returnValue': False, 'errorText': 'Service does not exist'})
    await pg.evaluate("__tv.inputsReply = {returnValue: true, devices: [{appId: 'com.webos.app.hdmi1', label: 'PS5'}]}")
    await pg.wait_for_timeout(4500)
    names = await pg.evaluate("[...document.querySelectorAll('.tile .name')].map(e=>e.textContent)")
    assert 'PS5' in names, f"inputs never reloaded: {names}"

@test
async def dropped_app_subscription_is_renewed(b, tmp):
    pg = await open_app(b, tmp)
    before = await pg.evaluate("__tv.calls.filter(u=>/listLaunchPoints/.test(u)).length")
    await pg.evaluate("__tv.push('list', {returnValue: false, errorText: 'Service restarted'})")
    await pg.wait_for_timeout(4500)
    after = await pg.evaluate("__tv.calls.filter(u=>/listLaunchPoints/.test(u)).length")
    assert after > before, "app list subscription was never renewed after it dropped"

# ---------- PIN-1: pins must behave as shown ----------
@test
async def pinning_lg_home_shows_it_on_home(b, tmp):
    pg = await open_app(b, tmp)
    await to_all_apps(pg)
    await focus_named(pg, 'LG Home')
    await pg.keyboard.down('Enter'); await pg.wait_for_timeout(900); await pg.keyboard.up('Enter')
    await pg.keyboard.press('Enter')       # "Add to Home"
    await pg.keyboard.press('Escape'); await pg.wait_for_timeout(100)
    names = await pg.evaluate("[...document.querySelectorAll('.grid')[0].querySelectorAll('.tile .name')].map(e=>e.textContent)")
    assert 'LG Home' in names, f"pinned LG Home but Home shows {names}"

@test
async def move_left_is_not_offered_past_a_hidden_pin(b, tmp):
    """A pin for an app that's gone is hidden; Move left/right must count only the visible tiles."""
    pg = await open_app(b, tmp, setup="localStorage.setItem('pins', JSON.stringify(['gone.app', 'org.kipper.tv', 'youtube.leanback.v4']))")
    await focus_named(pg, 'Kipper')       # first visible tile
    await pg.keyboard.down('Enter'); await pg.wait_for_timeout(900); await pg.keyboard.up('Enter')
    items = await pg.evaluate("[...document.querySelectorAll('#menu .item')].map(e=>e.textContent)")
    assert 'Move left' not in items, f"first visible tile offers {items}"
    await pg.keyboard.press('Enter')      # Move right
    await pg.wait_for_timeout(100)
    names = await pg.evaluate("[...document.querySelectorAll('.grid')[0].querySelectorAll('.tile .name')].map(e=>e.textContent)")
    assert names[:2] == ['YouTube', 'Kipper'], f"Move right gave {names}"

# ---------- existing behaviour these fixes touch (guards, not bug reproductions) ----------
@test
async def hold_home_cold_start_opens_lg_home(b, tmp):
    pg = await open_app(b, tmp, launch_params='{"lgHome":true}')
    assert await pg.evaluate("__tv.launched") == ['com.webos.app.home']
    assert await pg.evaluate("__tv.closed") == 0

@test
async def relaunch_opens_lg_home_only_when_asked(b, tmp):
    pg = await open_app(b, tmp)
    await pg.evaluate("document.dispatchEvent(new CustomEvent('webOSRelaunch', {detail: {activateType: 'home', launchType: 'homeKey'}}))")
    await pg.wait_for_timeout(50)
    assert await pg.evaluate("__tv.launched") == [], "a normal Home press opened something"
    await pg.evaluate("document.dispatchEvent(new CustomEvent('webOSRelaunch', {detail: {lgHome: true}}))")
    await pg.wait_for_timeout(50)
    assert await pg.evaluate("__tv.launched") == ['com.webos.app.home']

@test
async def lg_home_tile_opens_it_without_closing_home(b, tmp):
    pg = await open_app(b, tmp)
    await to_all_apps(pg)
    await focus_named(pg, 'LG Home')
    await pg.keyboard.press('Enter'); await pg.wait_for_timeout(100)
    assert await pg.evaluate("__tv.launched") == ['com.webos.app.home']
    assert await pg.evaluate("__tv.closed") == 0

@test
async def add_then_remove_a_pin(b, tmp):
    pg = await open_app(b, tmp)
    await to_all_apps(pg)
    await focus_named(pg, 'App 03')
    await pg.keyboard.down('Enter'); await pg.wait_for_timeout(900); await pg.keyboard.up('Enter')
    await pg.keyboard.press('Enter')                      # Add to Home
    assert 'app.03' in await pg.evaluate("JSON.parse(localStorage.getItem('pins'))")
    await pg.keyboard.down('Enter'); await pg.wait_for_timeout(900); await pg.keyboard.up('Enter')
    items = await pg.evaluate("[...document.querySelectorAll('#menu .item')].map(e=>e.textContent)")
    assert items[0] == 'Remove from Home', items
    await pg.keyboard.press('Enter')
    assert 'app.03' not in await pg.evaluate("JSON.parse(localStorage.getItem('pins'))")

@test
async def back_from_all_apps_returns_home_and_back_on_home_does_nothing(b, tmp):
    pg = await open_app(b, tmp)
    await to_all_apps(pg)
    assert await pg.evaluate("document.getElementById('heading').textContent") == 'All apps'
    await pg.keyboard.press('Escape'); await pg.wait_for_timeout(50)
    assert await pg.evaluate("document.getElementById('heading').textContent") == 'Home'
    await pg.keyboard.press('Escape'); await pg.wait_for_timeout(50)
    assert await pg.evaluate("document.getElementById('heading').textContent") == 'Home'
    assert pg.errors == [], pg.errors

async def main(only=None):
    failed = 0
    async with async_playwright() as p:
        b = await p.chromium.launch()
        for t in TESTS:
            if only and t.__name__ not in only: continue
            with tempfile.TemporaryDirectory() as tmp:
                try:
                    await t(b, tmp); print("PASS", t.__name__)
                except Exception as e:
                    failed += 1; print("FAIL", t.__name__, "-", e if isinstance(e, AssertionError) else traceback.format_exc())
        await b.close()
    print(f"{len(TESTS) - failed if not only else '-'} passed, {failed} failed")
    return failed

if __name__ == '__main__':
    sys.exit(1 if asyncio.run(main(sys.argv[1:])) else 0)
