"""Shared test harness: serves app/index.html with a fake webOS (PalmServiceBridge, PalmSystem)
injected, and gives tests control over Luna replies and subscriptions."""
import os, re
APP = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'app', 'index.html')

MOCK = r"""<script>
(function(){
  var T = window.__tv = {
    launched: [], closed: 0, subs: {}, launchReply: {returnValue: true}, launchDelay: 20,
    listReply: window.__presetList || null, inputsReply: window.__presetInputs || null, calls: [],
    push: function(kind, msg){ (T.subs[kind]||[]).forEach(function(b){ b.onservicecallback(JSON.stringify(msg)); }); }
  };
  window.PalmSystem = { launchParams: window.__launchParams || '{}', activate: function(){} };
  window.PalmServiceBridge = function(){};
  PalmServiceBridge.prototype.call = function(uri, p){
    var self = this; p = JSON.parse(p); T.calls.push(uri);
    var kind = /listLaunchPoints/.test(uri) ? 'list' : /getAllInputStatus/.test(uri) ? 'inputs' : /launch$/.test(uri) ? 'launch' : 'other';
    if (p.subscribe) (T.subs[kind] = T.subs[kind] || []).push(self);
    var reply = kind === 'list' ? T.listReply : kind === 'inputs' ? T.inputsReply : null;
    if (kind === 'launch') {
      T.launched.push(p.id);
      setTimeout(function(){ self.onservicecallback(JSON.stringify(T.launchReply)); }, T.launchDelay);
    } else if (reply) {
      setTimeout(function(){ self.onservicecallback(JSON.stringify(typeof reply === 'function' ? reply() : reply)); }, 10);
    }
  };
  window.close = function(){ T.closed++; };
})();
</script>"""

APPS = [{'id': 'org.kipper.tv', 'title': 'Kipper', 'iconColor': '#1d3f78'},
        {'id': 'youtube.leanback.v4', 'title': 'YouTube', 'iconColor': '#f00'},
        {'id': 'com.crunchyroll.webos.native', 'title': 'Crunchyroll', 'iconColor': '#f47521'},
        {'id': 'org.webosbrew.hbchannel', 'title': 'Homebrew Channel', 'iconColor': '#2e4a2a'}] + \
       [{'id': 'app.%02d' % i, 'title': 'App %02d' % i, 'iconColor': '#335'} for i in range(14)]
INPUTS = [{'appId': 'com.webos.app.hdmi%d' % k, 'label': 'HDMI %d' % k, 'connected': True} for k in (1, 2, 3, 4)]

def page_html(tmpdir, launch_params='{}'):
    h = open(APP).read()
    pre = '<script>window.__launchParams = %r;</script>' % launch_params
    h = h.replace('<script>', pre + MOCK + '<script>', 1)
    out = os.path.join(tmpdir, 'index.html')
    open(out, 'w').write(h)
    return 'file://' + out

async def open_app(browser, tmpdir, launch_params='{}', list_reply=None, inputs_reply=None, setup=None):
    import json
    pg = await browser.new_page(viewport={'width': 1920, 'height': 1080})
    errors = []
    pg.on('pageerror', lambda e: errors.append(str(e)))
    lr = json.dumps(list_reply if list_reply is not None else {'returnValue': True, 'launchPoints': APPS})
    ir = json.dumps(inputs_reply if inputs_reply is not None else {'returnValue': True, 'devices': INPUTS})
    await pg.add_init_script("window.__presetList = %s; window.__presetInputs = %s; %s" % (lr, ir, setup or ''))
    await pg.goto(page_html(tmpdir, launch_params))
    await pg.wait_for_timeout(150)
    pg.errors = errors
    return pg
