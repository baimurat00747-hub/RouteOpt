const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync('assets/mapgl/map_bridge.js', 'utf8');

function fixture(supported = true) {
  const events = [], handlers = {}, markers = [], timers = [], lines = [], circles = [];
  let instance, script, creates = 0, destroys = 0;
  const canvas = {width: 800, height: 600};
  const container = {clientWidth: 400, clientHeight: 800};
  const frames = [];
  class Map {
    constructor(_, options) { this.options = options; this.styleState = options.styleState; instance = this; creates++; }
    on(type, callback) { handlers[type] = callback; }
    patchStyleState(state) { this.styleState = state; handlers.styleload(); }
    getStyleState() { return this.styleState; }
    setCenter(center) { this.center = center; handlers.centerstart?.({isUser:false}); }
    setZoom(zoom) { this.zoom = zoom; }
    fitBounds(bounds, options) { this.fittedBounds = bounds; this.fitOptions = options; }
    getZoom() { return this.zoom ?? this.options.zoom; }
    getCenter() { return this.center ?? this.options.center; }
    getBounds() { return this.bounds ?? {southWest: [76.93, 43.23], northEast: [76.95, 43.25]}; }
    getCanvas() { return canvas; }
    invalidateSize() { this.invalidations = (this.invalidations ?? 0) + 1; }
    destroy() { destroys++; }
  }
  const window = { MapBridge: { postMessage: (message) => events.push(JSON.parse(message)) },
    mapgl: { Map, isSupported: () => supported, Marker: class {
      constructor(_, options) { this.options = options; markers.push(this); }
      destroy() { this.destroyed = true; }
    }, HtmlMarker: class {
      constructor(_, options) {
        this.options = options; markers.push(this);
        this.listeners = {};
        this.content = {addEventListener: (type, cb) => {this.listeners[type] = cb;},
          removeEventListener: (type) => {delete this.listeners[type];}};
      }
      getContent() { return this.content; }
      destroy() { this.destroyed = true; }
    }, Circle: class {
      constructor(_, options) { this.options = options; circles.push(this); }
      destroy() { this.destroyed = true; }
    }, Polyline: class {
      constructor(_, options) { this.options = options; lines.push(this); }
      destroy() { this.destroyed = true; }
    } }, addEventListener: (type, callback) => { handlers[type] = callback; } };
  const documentListeners = [];
  const document = { createElement: () => ({}),
    getElementById: () => container,
    addEventListener: (type, callback, options) => documentListeners.push({type, callback, options}),
    head: { appendChild: (value) => { script = value; } } };
  vm.runInNewContext(source, { window, mapgl: window.mapgl, document,
    requestAnimationFrame: (cb) => {frames.push(cb); return frames.length;}, cancelAnimationFrame: () => {},
    setTimeout: (callback) => { timers.push(callback); return timers.length; }, clearTimeout: () => {}, URL });

  const dispatch = (type, event = {}) => {
    for (const capture of [true, false]) {
      for (const l of documentListeners) {
        if (l.type === type && !!l.options?.capture === capture) l.callback(event);
      }
    }
  };
  return { window, handlers, events, markers, timers, script, lines, circles, canvas, container, frames,
    documentListeners, dispatch,
    get instance() { return instance; }, get creates() { return creates; }, get destroys() { return destroys; } };
}
const config = { key: 'sanitized-test-key', center: { lat: 43.24, lon: 76.94 }, zoom: 17, immersive: true };

test('saved area bounds have an independent outline, geographic fit and bounded cleanup', () => {
  const f = fixture();
  f.window.trafficMap.init(config);
  f.handlers.styleload(); f.handlers.idle();
  const sw = {lat:43.23,lon:76.93}, ne = {lat:43.25,lon:76.95};
  f.window.trafficMap.setGeometry([sw, ne]);
  const route = f.lines[0];
  f.window.trafficMap.setAreaBounds([sw, ne]);
  assert.equal(f.lines.length, 2);
  assert.equal(route.destroyed, undefined);
  assert.equal(f.lines[1].options.coordinates.length, 5);
  assert.deepEqual(Array.from(f.instance.fittedBounds.southWest), [76.93,43.23]);
  assert.deepEqual(Array.from(f.instance.fittedBounds.northEast), [76.95,43.25]);
  assert.equal(f.instance.fitOptions.skipMapPadding, true);
  assert.equal(f.window.trafficMap.snapshot().hasAreaOutline, true);
  const outline = f.lines[1];
  f.window.trafficMap.setAreaBounds([]);
  assert.equal(outline.destroyed, true);
  assert.equal(route.destroyed, undefined);
  assert.equal(f.window.trafficMap.snapshot().hasAreaOutline, false);
  f.window.trafficMap.setAreaBounds([ne, sw]);
  assert.equal(f.window.trafficMap.snapshot().hasAreaOutline, false);
  f.window.trafficMap.setAreaBounds([sw, ne]);
  f.window.trafficMap.dispose();
  assert.equal(f.lines.at(-1).destroyed, true);
  assert.equal(f.creates, 1);
});

test('GPS centers preserve selected zoom and only user center changes signal pan', () => {
  const f = fixture();
  f.window.trafficMap.init(config);
  f.handlers.styleload(); f.handlers.idle();
  f.instance.setZoom(19);
  f.window.trafficMap.setCenter(config.center);
  f.window.trafficMap.setCenter({lat:43.25,lon:76.95});
  assert.equal(f.instance.getZoom(), 19);
  assert.deepEqual(Array.from(f.instance.center), [76.95, 43.25]);
  assert.equal(f.events.filter(e => e.type === 'user_pan').length, 0);
  f.handlers.centerstart({isUser:false});
  f.handlers.centerstart({});
  assert.equal(f.events.filter(e => e.type === 'user_pan').length, 0);
  f.handlers.centerstart({isUser:true});
  assert.equal(f.events.filter(e => e.type === 'user_pan').length, 1);
  f.window.trafficMap.dispose();
  f.handlers.centerstart({isUser:true});
  assert.equal(f.events.filter(e => e.type === 'user_pan').length, 1);
});

test('requires simulated style and idle events; converts A/B and taps in both directions', () => {
  const f = fixture();
  f.script.onload();
  f.window.trafficMap.init(config);
  f.window.trafficMap.init(config);
  assert.equal(f.creates, 1);
  assert.equal(f.instance.options.enableTrackResize, true);
  assert.deepEqual(Array.from(f.instance.options.center), [76.94, 43.24]);
  f.handlers.idle();
  assert.equal(f.events.some((e) => e.type === 'ready'), false);
  f.handlers.styleload();
  f.handlers.idle();
  f.handlers.idle();
  assert.equal(f.events.filter((e) => e.type === 'ready').length, 1);
  assert.equal(f.instance.styleState.immersiveRoadsOn, true);
  f.handlers.click({ lngLat: [76.95, 43.25] });
  assert.deepEqual(f.events.find((e) => e.type === 'tap').point, { lat: 43.25, lon: 76.95 });
  f.window.trafficMap.setPoints({ A: config.center, B: { lat: 100, lon: 76 } });
  assert.equal(f.markers.length, 1);
  assert.deepEqual(Array.from(f.markers[0].options.coordinates), [76.94, 43.24]);
  f.window.trafficMap.setPoints({});
  assert.equal(f.markers[0].destroyed, true);
});

test('offline and timeout stop late successes and release the map', () => {
  for (const action of ['offline', 'timeout', 'styleloaderror']) {
    const f = fixture();
    f.window.trafficMap.init(config);
    if (action === 'timeout') f.timers[0](); else f.handlers[action]();
    f.handlers.styleload(); f.handlers.idle();
    assert.equal(f.destroys, 1);
    assert.equal(f.events.some((e) => e.type === 'ready'), false);
    assert.equal(f.events.filter((e) => e.type === 'error').length, 1);
    assert.equal(JSON.stringify(f.events).includes(config.key), false);
  }
});

test('rendered map survives offline, tile failure and page hiding without a new map', () => {
  const f = fixture();
  f.window.trafficMap.init(config);
  f.handlers.styleload(); f.handlers.idle();
  f.window.trafficMap.setPoints({GPS: config.center});
  f.handlers.offline();
  f.handlers.error({type: 'tileloaderror'});
  f.handlers.pagehide?.({persisted: true});
  f.handlers.pagehide?.({persisted: false});
  assert.equal(f.window.trafficMap.snapshot().ready, true);
  assert.equal(f.window.trafficMap.snapshot().markerCount, 1);
  assert.equal(f.destroys, 0);
  assert.equal(f.creates, 1);
  assert.equal(f.events.some(e => e.type === 'error'), false);
  f.window.trafficMap.setView({lat:43.25, lon:76.95}, 18);
  assert.deepEqual(Array.from(f.instance.center), [76.95,43.25]);
  f.window.trafficMap.dispose();
  assert.equal(f.destroys, 1);
});

test('zero-size canvas is not ready until native layout provides a drawing area', () => {
  const f = fixture();
  f.canvas.width = 0; f.canvas.height = 0;
  f.window.trafficMap.init(config);
  f.handlers.styleload(); f.handlers.idle();
  assert.equal(f.instance.invalidations, 1);
  assert.equal(f.events.some(e => e.type === 'ready'), false);
  assert.equal(f.window.trafficMap.snapshot().canvasWidth, 0);
  f.canvas.width = 1320; f.canvas.height = 2682;
  f.handlers.idle();
  assert.equal(f.window.trafficMap.snapshot().ready, true);
  assert.equal(f.window.trafficMap.snapshot().canvasHeight, 2682);
  assert.equal(f.creates, 1);
});

test('cached SDK waits for a nonzero WebView layout before creating its map', () => {
  const f = fixture();
  f.container.clientWidth = 0; f.container.clientHeight = 0;
  f.window.trafficMap.init(config);
  assert.equal(f.creates, 0);
  f.frames.shift()();
  assert.equal(f.creates, 0);
  assert.equal(f.timers.length, 1, 'layout waits must not extend the deadline');
  f.container.clientWidth = 440; f.container.clientHeight = 894;
  f.frames.shift()();
  assert.equal(f.creates, 1);
  f.handlers.styleload(); f.handlers.idle();
  assert.equal(f.window.trafficMap.snapshot().ready, true);
});

test('unsupported and SDK download failure are explicit and never start a map', () => {
  const f = fixture(false);
  f.window.trafficMap.init(config);
  assert.equal(f.creates, 0);
  assert.equal(f.events.at(-1).code, 'unsupported');
  const g = fixture();
  g.script.onerror();
  assert.equal(g.events.at(-1).code, 'network');
  assert.equal(g.creates, 0);
});

test('SDK authorization and context failures become sanitized errors', () => {
  for (const [type, code] of [['invalidtilekey', 'access'], ['styleloaderror', 'style'], ['webglcontextlost', 'unsupported']]) {
    const f = fixture();
    f.window.trafficMap.init(config);
    f.handlers.error({ type, url: 'https://provider/?key=private', message: 'private upstream response' });
    assert.equal(f.events.at(-1).code, code);
    assert.equal(f.destroys, 1);
    assert.equal(JSON.stringify(f.events).includes('private'), false);
  }
});

test('2D mode avoids immersive style/models; geographic overlay and GPS dispose cleanly', () => {
  const f = fixture();
  f.window.trafficMap.init({ ...config, immersive: false, style: 'immersive-style' });
  assert.equal(f.instance.options.graphicsPreset, 'light');
  assert.equal(f.instance.options.pitch, 0);
  assert.equal(f.instance.options.style, undefined);
  assert.equal(f.instance.styleState.immersiveRoadsOn, false);
  f.handlers.styleload(); f.handlers.idle();
  f.window.trafficMap.setPoints({GPS: config.center, D: {lat:43.25,lon:76.94}});
  assert.equal(f.markers.length, 2);
  f.window.trafficMap.setGeometry([config.center, {lat:43.25,lon:76.95}]);
  assert.deepEqual(Array.from(f.lines[0].options.coordinates[0]), [76.94,43.24]);
  assert.equal(f.window.trafficMap.snapshot().hasGeometry, true);
  f.window.trafficMap.setGeometry([{lat:100,lon:76}, config.center]);
  assert.equal(f.lines[0].destroyed, true);
  assert.equal(f.window.trafficMap.snapshot().hasGeometry, false);
  f.window.trafficMap.setGeometry([config.center, {lat:43.25,lon:76.95}]);
  f.window.trafficMap.dispose();
  assert.equal(f.lines[1].destroyed, true);
  assert.equal(f.markers.every(marker => marker.destroyed), true);
});

test('nearby intersection markers replace and dispose without stale schemes', () => {
  const f = fixture();
  f.window.trafficMap.init({ ...config, immersive: false });
  f.window.trafficMap.setIntersections([{id:'first',point:config.center}, {id:'second',point:{lat:43.241, lon:76.941}}]);
  assert.equal(f.window.trafficMap.snapshot().intersectionCount, 2);
  assert.equal(f.markers[0].options.html.includes('>1</button>'), true);
  f.window.trafficMap.setIntersections([]);
  assert.equal(f.window.trafficMap.snapshot().intersectionCount, 0);
  assert.equal(f.markers[0].destroyed, true);
  assert.equal(f.markers[1].destroyed, true);
  f.window.trafficMap.setIntersections([{id:'first',point:config.center}]);
  f.window.trafficMap.dispose();
  assert.equal(f.markers[2].destroyed, true);
  assert.equal(f.window.trafficMap.snapshot().intersectionCount, 0);
});

test('dark style, zoom and marker selection preserve map interaction boundaries', () => {
  const f = fixture(); f.window.trafficMap.init({...config, immersive:false, darkStyle:'official-dark-style'});
  assert.equal(f.instance.options.style,'official-dark-style');
  f.window.trafficMap.zoomBy(1); assert.equal(f.instance.zoom,18);
  f.window.trafficMap.zoomBy(99); assert.equal(f.instance.zoom,18);
  f.handlers.styleload(); f.handlers.idle();
  f.window.trafficMap.setIntersections([{id:'osm-123',point:config.center}],7);
  const click = f.markers[0].listeners.click;
  let prevented = false, stopped = false;
  click({preventDefault(){prevented=true;},stopPropagation(){stopped=true;}});
  assert.equal(prevented && stopped,true);
  assert.equal(f.markers[0].options.preventMapInteractions,true);
  assert.deepEqual(f.events.at(-1),{version:1,type:'intersection_tap',id:'osm-123',generation:7});
  f.handlers.click({lngLat:[76,43],originalEvent:{defaultPrevented:true}});
  assert.equal(f.events.some(e => e.type === 'tap'),false);
  f.window.trafficMap.setIntersections([],8);
  const count = f.events.length;
  click({preventDefault(){},stopPropagation(){}});
  assert.equal(f.events.length,count);
  f.handlers.click({lngLat:[76,43]});
  assert.equal(f.events.at(-1).type,'tap');
  f.window.trafficMap.dispose();
  click({preventDefault(){},stopPropagation(){}});
  assert.equal(f.events.at(-1).type,'tap');
});


test('route fit covers every valid point, forwards panel padding and drops invalid points', () => {
  const f = fixture(); f.window.trafficMap.init({...config, immersive:false});
  f.handlers.styleload(); f.handlers.idle();

  const route = [{lat:43.238,lon:76.944}, {lat:43.27,lon:76.99}, {lat:43.25,lon:76.90},
    {lat:100,lon:76.95}, {lat:43.2,lon:NaN}, null, {lat:43.239}, {lat:43.239,lon:76.945}];
  f.window.trafficMap.fitBounds(route, {top:172, bottom:300, left:24, right:88});
  assert.deepEqual(Array.from(f.instance.fittedBounds.southWest), [76.90,43.238]);
  assert.deepEqual(Array.from(f.instance.fittedBounds.northEast), [76.99,43.27]);
  assert.deepEqual({...f.instance.fitOptions.padding}, {top:172, bottom:300, left:24, right:88});
  assert.equal(f.instance.fitOptions.skipMapPadding, true);

  f.window.trafficMap.fitBounds(route, {top:-5, bottom:'x', left:NaN, right:1000});
  assert.deepEqual({...f.instance.fitOptions.padding}, {top:0, bottom:0, left:0, right:352});
  f.window.trafficMap.fitBounds(route, {top:600, bottom:600, left:0, right:0});
  assert.equal(f.instance.fitOptions.padding.top + f.instance.fitOptions.padding.bottom, 752);

  f.window.trafficMap.fitBounds([{lat:43.24,lon:76.94}, {lat:91,lon:0}], {});
  const [w, s] = f.instance.fittedBounds.southWest, [e, n] = f.instance.fittedBounds.northEast;
  assert.ok(n - s >= 0.00099 && e - w >= 0.00099);
  const fitted = f.instance.fittedBounds;
  f.window.trafficMap.fitBounds([{lat:100,lon:0}, null], {top:10});
  f.window.trafficMap.fitBounds('not a list', {top:10});
  assert.equal(f.instance.fittedBounds, fitted);
  f.window.trafficMap.dispose();
  f.window.trafficMap.fitBounds(route, {top:10});
  assert.equal(f.instance.fittedBounds, fitted);
});

test('selected place has its own marker independent of route endpoints', () => {
  const f = fixture(); f.window.trafficMap.init({...config, immersive:false});
  f.handlers.styleload(); f.handlers.idle();
  f.window.trafficMap.setPoints({B: config.center, P: {lat:43.25,lon:76.95}});
  assert.equal(f.markers.length, 2);
  const selected = f.markers.find(m => m.options.label.text === 'Выбрано');
  assert.deepEqual(Array.from(selected.options.coordinates), [76.95,43.25]);
  f.window.trafficMap.setPoints({B: config.center, P: {lat:91,lon:0}});
  assert.equal(selected.destroyed, true);
  assert.equal(f.window.trafficMap.snapshot().markerCount, 1);
});

test('search radius is a geographic noninteractive circle, updated and disposed', () => {
  const f = fixture(); f.window.trafficMap.init({...config, immersive:false});
  f.window.trafficMap.setSearchArea(config.center,250);
  assert.equal(f.circles[0].options.radius,250);
  assert.equal(f.circles[0].options.interactive,false);
  assert.deepEqual(Array.from(f.circles[0].options.coordinates),[76.94,43.24]);
  f.window.trafficMap.setSearchArea(config.center,275);
  assert.equal(f.circles[0].destroyed,true);
  assert.equal(f.circles[1].options.radius,275);
  f.window.trafficMap.setSearchArea(config.center,276);
  assert.equal(f.circles[1].destroyed,true);assert.equal(f.circles.length,2);
  f.window.trafficMap.setSearchArea(config.center,1000);
  f.window.trafficMap.dispose();assert.equal(f.circles[2].destroyed,true);
});

test('camera reports carry centre, zoom, bounds and the user flag, numbers only', () => {
  const f = fixture(); f.window.trafficMap.init({...config, immersive:false});
  const cameras = () => f.events.filter(e => e.type === 'camera');

  f.handlers.moveend();
  assert.equal(cameras().length, 0);
  f.handlers.styleload(); f.handlers.idle();
  assert.deepEqual(cameras().at(-1), {version:1, type:'camera', center:{lat:43.24, lon:76.94}, zoom:17,
    bounds:{sw:{lat:43.23, lon:76.93}, ne:{lat:43.25, lon:76.95}}, user:false});

  f.handlers.idle(); f.handlers.moveend();
  assert.equal(cameras().length, 1);

  f.window.trafficMap.setCenter({lat:43.26, lon:76.96});
  f.handlers.moveend();
  assert.equal(cameras().at(-1).user, false);
  assert.deepEqual(cameras().at(-1).center, {lat:43.26, lon:76.96});

  f.instance.center = [76.97, 43.27];
  f.handlers.centerstart({isUser:true});
  f.handlers.moveend();
  assert.equal(cameras().at(-1).user, true);
  assert.equal(f.events.filter(e => e.type === 'user_pan').length, 1);
  f.instance.zoom = 15;
  f.handlers.zoomstart({isUser:true});
  f.handlers.moveend();
  assert.equal(cameras().at(-1).user, true);
  assert.equal(cameras().at(-1).zoom, 15);
  assert.equal(f.events.filter(e => e.type === 'user_pan').length, 1);
  f.handlers.zoomstart({isUser:false}); f.instance.zoom = 14; f.handlers.moveend();
  assert.equal(cameras().at(-1).user, false);
  for (const camera of cameras()) {
    assert.deepEqual(Object.keys(camera).sort(), ['bounds', 'center', 'type', 'user', 'version', 'zoom']);
  }
  assert.equal(JSON.stringify(f.events).includes(config.key), false);

  f.instance.bounds = {southWest: [76.93, 100], northEast: 'x'};
  f.instance.zoom = 13; f.handlers.moveend();
  assert.equal('bounds' in cameras().at(-1), false);
  const count = cameras().length;
  f.instance.center = [NaN, 43.2]; f.instance.zoom = 12; f.handlers.moveend();
  assert.equal(cameras().length, count);

  f.instance.getBounds = () => { throw new Error('private https://provider/?key=secret'); };
  f.instance.center = [76.9, 43.2]; f.handlers.moveend();
  assert.equal(cameras().length, count + 1);
  assert.deepEqual(cameras().at(-1), {version:1, type:'camera', center:{lat:43.2, lon:76.9}, zoom:12, user:false});
  assert.equal(JSON.stringify(f.events).includes('secret'), false);
  f.instance.center = [76.91, 43.21];
  f.window.trafficMap.dispose();
  f.handlers.moveend();
  assert.equal(cameras().length, count + 1);
});

test('category result markers are numbered, open their card and never become map taps', () => {
  const f = fixture(); f.window.trafficMap.init({...config, immersive:false});
  f.handlers.styleload(); f.handlers.idle();
  const results = [{lat:43.24, lon:76.94}, {lat:43.245, lon:76.945}];
  f.window.trafficMap.setResults(results, 3, 1);
  assert.equal(f.window.trafficMap.snapshot().resultCount, 2);
  const [first, second] = f.markers;
  assert.equal(first.options.html.includes('data-result-marker'), true);
  assert.equal(first.options.html.includes('>1</button>'), true);
  assert.equal(second.options.html.includes('>2</button>'), true);

  assert.equal(second.options.html.includes('background:#2b6386'), true);
  assert.equal(first.options.html.includes('background:#2b6386'), false);
  assert.equal(first.options.preventMapInteractions, true);
  assert.deepEqual(Array.from(second.options.coordinates), [76.945, 43.245]);
  let prevented = false, stopped = false;
  second.listeners.click({preventDefault(){prevented=true;}, stopPropagation(){stopped=true;}});
  assert.equal(prevented && stopped, true);
  assert.deepEqual(f.events.at(-1), {version:1, type:'result_tap', index:1, generation:3});

  f.handlers.click({lngLat:[76.94, 43.24], originalEvent:{target:{closest: (s) => s.includes('[data-result-marker]') ? {} : null}}});
  assert.equal(f.events.some(e => e.type === 'tap'), false);

  f.window.trafficMap.setResults([{lat:43.25, lon:76.95}], 4);
  assert.equal(first.destroyed && second.destroyed, true);
  const count = f.events.length;
  first.listeners.click?.({preventDefault(){}, stopPropagation(){}});
  assert.equal(f.events.length, count);

  for (const bad of [[{lat:100, lon:0}], 'x', Array.from({length:51}, () => results[0])]) {
    f.window.trafficMap.setResults(bad, 5);
    assert.equal(f.window.trafficMap.snapshot().resultCount, 0);
  }
  f.window.trafficMap.setResults(results, -1);
  assert.equal(f.window.trafficMap.snapshot().resultCount, 0);
  f.window.trafficMap.setResults(results, 6);
  f.window.trafficMap.dispose();
  assert.equal(f.markers.slice(-2).every(m => m.destroyed), true);
  assert.equal(f.window.trafficMap.snapshot().resultCount, 0);
});

test('a finger tap that MapGL itself cancelled still selects; the other guards stay (UX04)', () => {
  const f = fixture(); f.window.trafficMap.init({...config, immersive:false});
  const taps = () => f.events.filter(e => e.type === 'tap').length;

  f.handlers.click({lngLat:[76.95, 43.25], originalEvent:{type:'touchend', defaultPrevented:true}});
  assert.equal(taps(), 0);
  f.handlers.styleload(); f.handlers.idle();


  const canvas = {closest: () => null};
  f.handlers.click({lngLat:[76.9455, 43.23825],
    originalEvent:{type:'touchend', defaultPrevented:true, target:canvas}});
  assert.deepEqual(f.events.at(-1), {version:1, type:'tap', point:{lat:43.23825, lon:76.9455}});
  assert.equal(taps(), 1);

  for (const selector of ['[data-intersection-marker]', '[data-result-marker]']) {
    const marker = {closest: (s) => s.includes(selector) ? {} : null};
    f.handlers.click({lngLat:[76.95, 43.25],
      originalEvent:{type:'touchend', defaultPrevented:true, target:marker}});
  }


  for (const type of ['click', 'mouseup', 'pointerup', ['touchend'], undefined]) {
    f.handlers.click({lngLat:[76.95, 43.25], originalEvent:{type, defaultPrevented:true}});
  }
  assert.equal(taps(), 1);

  f.window.trafficMap.dispose();
  f.handlers.click({lngLat:[76.95, 43.25], originalEvent:{type:'touchend', defaultPrevented:true}});
  assert.equal(taps(), 1);
});

test('tap trace is off by default; a diagnostic build counts named boundaries only', () => {
  const plain = fixture(); plain.window.trafficMap.init({...config, immersive:false});
  plain.handlers.styleload(); plain.handlers.idle();
  plain.handlers.click({lngLat:[76.95, 43.25], originalEvent:{type:'pointerup'}});
  assert.equal(Object.keys(plain.window.trafficMap.trace()).length, 0);
  assert.equal(plain.documentListeners.length, 0);
  assert.equal(plain.handlers.touchstart, undefined);
  assert.equal(plain.events.filter(e => e.type === 'tap').length, 1);

  const f = fixture(); f.window.trafficMap.init({...config, immersive:false, trace:true});

  assert.equal(f.documentListeners.filter(l => l.options?.capture).length, 10);
  assert.equal(f.documentListeners.every(l => l.options?.passive === true), true);
  f.dispatch('touchstart'); f.dispatch('touchend', {defaultPrevented:true});
  f.handlers.click({lngLat:[76.95, 43.25], originalEvent:{type:'click'}});
  f.handlers.styleload(); f.handlers.idle();
  f.handlers.touchstart(); f.handlers.touchend();

  f.handlers.click({lngLat:[76.95, 43.25], originalEvent:{type:'pointerup'}, target:{id:'poi'}});


  f.handlers.click({lngLat:[76.95, 43.25], originalEvent:{type:'touchend', defaultPrevented:true}});
  f.handlers.click({lngLat:[76.95, 43.25], originalEvent:{type:'click', defaultPrevented:true}});
  f.handlers.click({lngLat:[76.95, 43.25],
    originalEvent:{type:'click', target:{closest: () => ({})}}});
  f.handlers.click({lngLat:[76.95, 43.25], originalEvent:{type:'Weird-Type 43.2'}});
  f.handlers.click({lngLat:[76.95, 43.25]});
  f.handlers.centerstart({isUser:true}); f.handlers.zoomstart({isUser:false});
  f.handlers.zoomstart({}); f.handlers.moveend();
  f.window.trafficMap.setIntersections([{id:'trace_a', point:config.center}], 0);
  f.markers.at(-1).listeners.click({preventDefault(){}, stopPropagation(){}});
  const t = f.window.trafficMap.trace();
  assert.equal(t['dom.touchstart'], 1);
  assert.equal(t['dom.touchend'], 1);
  assert.equal(t['dom.touchend.prevented'], 1);
  assert.equal(t['sdk.touchstart'], 1);
  assert.equal(t['sdk.click'], 7);
  assert.equal(t['sdk.click.drop_not_ready'], 1);
  assert.equal(t['sdk.click.origin_pointerup'], 1);
  assert.equal(t['sdk.click.origin_touchend'], 1);
  assert.equal(t['sdk.click.origin_other'], 1);
  assert.equal(t['sdk.click.origin_none'], 1);
  assert.equal(t['sdk.click.with_target'], 1);
  assert.equal(t['sdk.click.drop_prevented'], 1);
  assert.equal(t['sdk.click.touch_prevented'], 1);
  assert.equal(t['sdk.click.drop_marker'], 1);
  assert.equal(t['sent.tap'], 4);
  assert.equal(f.events.filter(e => e.type === 'tap').length, 4);
  assert.equal(t['sdk.centerstart.user_true'], 1);
  assert.equal(t['sent.user_pan'], 1);
  assert.equal(t['sdk.zoomstart.user_false'], 1);
  assert.equal(t['sdk.zoomstart.user_missing'], 1);
  assert.equal(t['sdk.moveend'], 1);
  assert.equal(t['sdk.has_getbounds'], 1);
  assert.equal(t['sdk.has_fitbounds'], 1);
  assert.equal(t['marker.intersection.click'], 1);
  assert.equal(t['sent.intersection_tap'], 1);

  for (const [name, value] of Object.entries(t)) {
    assert.match(name, /^[a-z][a-z_]*(\.[a-z][a-z_]*)*$/);
    assert.equal(Number.isInteger(value) && value >= 0, true);
  }
  assert.equal(JSON.stringify(t).includes(config.key), false);
  assert.equal(f.events.some(e => 'trace' in e || JSON.stringify(e).includes('sdk.')), false);

  t['sent.tap'] = 99;
  assert.equal(f.window.trafficMap.trace()['sent.tap'], 4);
  f.window.trafficMap.dispose();
  f.handlers.click({lngLat:[76.95, 43.25]});
  assert.equal(f.window.trafficMap.trace()['sent.tap'], 4);
});

test('trace records the init path and SDK failures without changing them', () => {

  const f = fixture(); f.window.trafficMap.init({...config, immersive:false, trace:true});
  f.handlers.error({type:'invalidtilekey', url:'https://tile-sdk.example/vt?key=secret'});
  const t = f.window.trafficMap.trace();
  assert.equal(t['init.called'], 1);
  assert.equal(t['init.map_created'], 1);
  assert.equal(t['page.webgl'], 0);
  assert.equal(t['sdk.error.invalidtilekey'], 1);
  assert.equal(t['fail.access'], 1);
  assert.equal(t['sent.error'], 1);
  assert.equal(f.events.at(-1).code, 'access');
  assert.equal(f.destroys, 1);
  assert.equal(JSON.stringify(t).includes('secret'), false);

  const g = fixture(false); g.window.trafficMap.init({...config, trace:true});
  assert.equal(g.window.trafficMap.trace()['fail.unsupported'], 1);
  assert.equal(g.window.trafficMap.trace()['init.map_created'], undefined);

  const h = fixture(); h.container.clientWidth = 0;
  h.window.trafficMap.init({...config, trace:true});
  assert.equal(h.window.trafficMap.trace()['init.wait_size'], 1);
  assert.equal(h.creates, 0);
});
