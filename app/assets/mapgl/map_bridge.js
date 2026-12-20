
(() => {
  'use strict';
  let map;
  let dead = false;
  let ready = false;
  let styleLoaded = false;
  const markers = {};
  const counts = { resources: 0, tiles: 0 };
  let observer;
  let timer;
  let sizingFrame;
  let polyline;
  let intersectionMarkers = [];
  let resultMarkers = [];
  let searchCircle;
  let areaOutline;

  let userCamera = false;
  let lastCamera = '';


  let trace;
  const tr = (name) => { if (trace) trace[name] = (trace[name] || 0) + 1; };
  const kind = (value) => typeof value === 'string' && /^[a-z][a-z_]{0,23}$/.test(value) ? value : 'other';
  const startTrace = () => {
    trace = {};

    for (const [name, context] of [['webgl', 'webgl'], ['webgl_two', 'webgl2']]) {
      let ok = false;
      try { ok = !!document.createElement('canvas')?.getContext?.(context); } catch (_) { ok = false; }
      trace[`page.${name}`] = ok ? 1 : 0;
    }
    const types = ['pointerdown', 'pointerup', 'pointercancel', 'touchstart', 'touchend',
      'touchcancel', 'mousedown', 'mouseup', 'click', 'contextmenu'];
    if (typeof document.addEventListener !== 'function') return;
    for (const type of types) {


      document.addEventListener(type, () => tr(`dom.${type}`), { capture: true, passive: true });
      document.addEventListener(type, (event) => {
        if (event.defaultPrevented) tr(`dom.${type}.prevented`);
      }, { passive: true });
    }
  };
  const send = (event) => {
    if (dead) return tr('bridge.dropped_dead');
    tr(`sent.${kind(event.type)}`);
    window.MapBridge.postMessage(JSON.stringify({ version: 1, ...event }));
  };
  const destroy = () => {
    clearTimeout(timer);
    if (sizingFrame) cancelAnimationFrame(sizingFrame);
    sizingFrame = undefined;
    if (observer) observer.disconnect();
    Object.values(markers).forEach((marker) => marker.destroy());
    if (polyline) polyline.destroy();
    if (searchCircle) searchCircle.destroy();
    if (areaOutline) areaOutline.destroy();
    areaOutline = undefined;
    searchCircle = undefined;
    intersectionMarkers.forEach((marker) => marker.destroy());
    intersectionMarkers = [];
    resultMarkers.forEach((marker) => marker.destroy());
    resultMarkers = [];
    polyline = undefined;
    if (map) map.destroy();
    map = undefined;
  };
  const fail = (code) => {
    if (dead) return;
    tr(`fail.${kind(code)}`);
    send({ type: 'error', code });
    dead = true;
    destroy();
  };
  const point = (p) => p && Number.isFinite(p.lat) && Number.isFinite(p.lon) &&
    Math.abs(p.lat) <= 90 && Math.abs(p.lon) <= 180;
  const lngLat = (value) => Array.isArray(value) && value.length >= 2 &&
    point({ lat: value[1], lon: value[0] }) ? { lat: value[1], lon: value[0] } : undefined;

  const reportCamera = () => {
    if (!map || dead || !ready) return;
    try {
      const center = typeof map.getCenter === 'function' ? lngLat(map.getCenter()) : undefined;
      const zoom = map.getZoom();
      if (!center || !Number.isFinite(zoom)) return;
      let bounds;
      try {

        const b = typeof map.getBounds === 'function' ? map.getBounds() : undefined;
        const sw = lngLat(b?.southWest), ne = lngLat(b?.northEast);
        if (sw && ne) bounds = { sw, ne };
      } catch (_) { bounds = undefined; }
      const key = JSON.stringify([center, zoom, bounds]);
      if (key === lastCamera && !userCamera) return;
      lastCamera = key;
      const user = userCamera;
      userCamera = false;
      send({ type: 'camera', center, zoom, ...(bounds ? { bounds } : {}), user });
    } catch (_) {                                                           }
  };
  window.trafficMap = {
    init(config) {
      if (map || dead) return;
      if (config?.trace === true && !trace) startTrace();
      tr('init.called');
      if (!timer) timer = setTimeout(() => fail('timeout'), 30000);
      const container = document.getElementById('map');
      if (!container || container.clientWidth <= 0 || container.clientHeight <= 0) {
        tr('init.wait_size');
        if (!sizingFrame) sizingFrame = requestAnimationFrame(() => {
          sizingFrame = undefined;
          window.trafficMap.init(config);
        });
        return;
      }
      try {
        if (!window.mapgl || !window.mapgl.isSupported()) return fail('unsupported');
        if (!config.key) return fail('missing_key');
        if (window.PerformanceObserver) {
          observer = new PerformanceObserver((list) => {
            for (const entry of list.getEntries()) {

              const url = new URL(entry.name);
              if (/(^|\.)(2gis\.com|2gis\.ru)$/.test(url.hostname)) {
                counts.resources++;
                if (/\/tiles?\//.test(url.pathname) || /(^|\.)tile\d*\./.test(url.hostname)) counts.tiles++;
              }
            }
          });
          observer.observe({ type: 'resource', buffered: true });
        }
        const options = {
          key: config.key, center: [config.center.lon, config.center.lat],
          zoom: config.zoom, minZoom: 11, maxZoom: 20, pitch: config.immersive ? 35 : 0, lang: 'ru',
          graphicsPreset: config.immersive ? 'immersive' : 'light',
          enableTrackResize: true,
          styleState: { immersiveRoadsOn: !!config.immersive },
          copyright: 'topLeft', controlsLayoutPadding: {top: 172, left: 16}, zoomControl: false,
          defaultBackgroundColor: '#e8ebe4',
        };
        if (config.immersive && config.style) options.style = config.style;
        else if (!config.immersive && config.darkStyle) options.style = config.darkStyle;
        map = new mapgl.Map('map', options);
        tr('init.map_created');
        if (trace) {
          for (const name of ['getCenter', 'getBounds', 'fitBounds']) {
            trace[`sdk.has_${name.toLowerCase()}`] = typeof map[name] === 'function' ? 1 : 0;
          }
          for (const type of ['touchstart', 'touchend', 'mousedown', 'mouseup', 'contextmenu']) {
            try { map.on(type, () => tr(`sdk.${type}`)); } catch (_) { tr('sdk.on_failed'); }
          }
        }
        map.on('styleload', () => {
          tr('sdk.styleload');
          if (dead || styleLoaded) return;
          styleLoaded = true;
          map.invalidateSize();
          send({ type: 'style_loaded' });
        });
        map.on('styleloaderror', () => fail('style'));


        const userFlag = (event) => event?.isUser === true ? 'user_true'
          : event?.isUser === false ? 'user_false' : 'user_missing';
        map.on('centerstart', (event) => {
          tr(`sdk.centerstart.${userFlag(event)}`);
          if (ready && !dead && event?.isUser === true) {
            userCamera = true;
            send({ type: 'user_pan' });
          }
        });

        map.on('zoomstart', (event) => {
          tr(`sdk.zoomstart.${userFlag(event)}`);
          if (ready && !dead && event?.isUser === true) userCamera = true;
        });
        map.on('moveend', () => {
          tr('sdk.moveend');
          reportCamera();
        });
        map.on('error', (event) => {
          tr(`sdk.error.${kind(event?.type)}`);

          if (event.type === 'styleloaderror') fail('style');
          else if (event.type === 'invalidtilekey') fail('access');
          else if (event.type === 'webglcontextlost') fail('unsupported');



        });
        map.on('idle', () => {
          if (dead || !styleLoaded) return;
          const canvas = map.getCanvas();
          if (!canvas || canvas.width <= 0 || canvas.height <= 0) return;
          if (!ready) {
            ready = true;
            clearTimeout(timer);
            send({ type: 'ready' });
          }
          send({ type: 'metrics', ...counts });

          reportCamera();
        });
        map.on('click', (event) => {
          const original = event.originalEvent;
          if (trace) {
            tr('sdk.click');
            tr(`sdk.click.origin_${original ? kind(original.type) : 'none'}`);
            if (event.target) tr('sdk.click.with_target');
          }







          const touch = typeof original?.type === 'string' && original.type.startsWith('touch');
          if (original?.defaultPrevented && !touch) return tr('sdk.click.drop_prevented');
          if (original?.defaultPrevented) tr('sdk.click.touch_prevented');
          if (original?.target?.closest?.('[data-intersection-marker],[data-result-marker]')) {
            return tr('sdk.click.drop_marker');
          }
          if (ready && !dead && event.lngLat) {
            send({ type: 'tap', point: { lat: event.lngLat[1], lon: event.lngLat[0] } });
          } else tr('sdk.click.drop_not_ready');
        });
      } catch (_) { tr('init.exception'); fail('initialization'); }
    },
    setPoints(points) {
      if (!map || dead) return;

      for (const name of ['A', 'B', 'GPS', 'D', 'P']) {
        if (markers[name]) { markers[name].destroy(); delete markers[name]; }
        if (point(points[name])) {
          markers[name] = new mapgl.Marker(map, {
            coordinates: [points[name].lon, points[name].lat],
            label: { text: { A: 'Старт', B: 'Куда едем', GPS: 'Я', D: 'Курс', P: 'Выбрано' }[name], color: '#ffffff', fontSize: 14 },
          });
        }
      }
    },


    fitBounds(points, padding) {
      if (!map || dead || !Array.isArray(points) || points.length > 4096) return;
      const valid = points.filter(point);
      if (!valid.length) return;
      let south = 90, north = -90, west = 180, east = -180;
      for (const p of valid) {
        south = Math.min(south, p.lat); north = Math.max(north, p.lat);
        west = Math.min(west, p.lon); east = Math.max(east, p.lon);
      }

      const minSpan = 0.001;
      if (north - south < minSpan) { const c = (north + south) / 2; south = c - minSpan / 2; north = c + minSpan / 2; }
      if (east - west < minSpan) { const c = (east + west) / 2; west = c - minSpan / 2; east = c + minSpan / 2; }
      const side = (value) => Number.isFinite(value) && value > 0 ? value : 0;
      let top = side(padding?.top), bottom = side(padding?.bottom);
      let left = side(padding?.left), right = side(padding?.right);
      const container = document.getElementById('map');
      const shrink = (a, b, size) => {
        const room = Math.max(0, (size || 0) - 48);
        return a + b <= room ? [a, b] : [a * room / (a + b), b * room / (a + b)];
      };
      [top, bottom] = shrink(top, bottom, container?.clientHeight);
      [left, right] = shrink(left, right, container?.clientWidth);
      map.fitBounds({ southWest: [west, south], northEast: [east, north] }, {
        skipMapPadding: true, padding: { top, bottom, left, right },
      });
    },
    setGeometry(points) {
      if (!map || dead) return;
      if (polyline) polyline.destroy();
      polyline = undefined;
      if (!Array.isArray(points) || points.length < 2 || points.length > 4096 || !points.every(point)) return;
      polyline = new mapgl.Polyline(map, {
        coordinates: points.map((p) => [p.lon, p.lat]),
        color: '#55a276', width: 6, renderingMode: '2d', zIndex: 10,
      });
    },
    setIntersections(points, generation = 0) {
      if (!map || dead) return;
      intersectionMarkers.forEach((marker) => marker.destroy());
      intersectionMarkers = [];
      if (!Number.isSafeInteger(generation) || generation < 0 || !Array.isArray(points) || points.length > 500 ||
          !points.every(p => point(p.point) && typeof p.id === 'string' && /^[A-Za-z0-9_:.-]{1,512}$/.test(p.id))) return;
      intersectionMarkers = points.map((p, index) => {
        const marker = new mapgl.HtmlMarker(map, {
          coordinates: [p.point.lon, p.point.lat], anchor: [24, 24], preventMapInteractions: true,
          html: `<button data-intersection-marker aria-label="Перекрёсток ${index + 1}" style="width:48px;height:48px;border-radius:12px;border:1px solid #245c45;background:#fcfcf8;color:#245c45;font:500 16px sans-serif;cursor:pointer">${index + 1}</button>`,
        });
        let active = true;
        const content = marker.getContent();
        const click = (event) => {
          event.preventDefault(); event.stopPropagation();
          tr('marker.intersection.click');
          if (active && !dead && ready) send({type: 'intersection_tap', id: p.id, generation});
        };
        content.addEventListener('click', click);
        return { destroy() { active = false; content.removeEventListener('click', click); marker.destroy(); } };
      });
    },



    setResults(points, generation = 0, selected = null) {
      if (!map || dead) return;
      resultMarkers.forEach((marker) => marker.destroy());
      resultMarkers = [];
      if (!Number.isSafeInteger(generation) || generation < 0 || !Array.isArray(points) ||
          points.length > 50 || !points.every(point)) return;
      resultMarkers = points.map((p, index) => {
        const chosen = selected === index;
        const marker = new mapgl.HtmlMarker(map, {
          coordinates: [p.lon, p.lat], anchor: [24, 24], preventMapInteractions: true,
          html: `<button data-result-marker aria-label="Место ${index + 1}" style="width:48px;height:48px;border-radius:24px;border:2px solid #2b6386;background:${chosen ? '#2b6386' : '#fcfcf8'};color:${chosen ? '#fcfcf8' : '#2b6386'};font:500 16px sans-serif;cursor:pointer">${index + 1}</button>`,
        });
        let active = true;
        const content = marker.getContent();
        const click = (event) => {
          event.preventDefault(); event.stopPropagation();
          tr('marker.result.click');
          if (active && !dead && ready) send({ type: 'result_tap', index, generation });
        };
        content.addEventListener('click', click);
        return { destroy() { active = false; content.removeEventListener('click', click); marker.destroy(); } };
      });
    },
    setSearchArea(center, radius) {
      if (!map || dead) return;
      if (searchCircle) searchCircle.destroy();
      searchCircle = undefined;
      if (!point(center) || !Number.isFinite(radius) || radius < 50 || radius > 1000 || radius % 25 !== 0) return;
      searchCircle = new mapgl.Circle(map, {
        coordinates: [center.lon, center.lat], radius,
        color: '#1769e022', strokeColor: '#1769e0', strokeWidth: 2,
        interactive: false, zIndex: 1,
      });
    },


    setAreaBounds(bounds) {
      if (!map || dead) return;
      if (areaOutline) areaOutline.destroy();
      areaOutline = undefined;
      if (!Array.isArray(bounds) || bounds.length !== 2 || !bounds.every(point)) return;
      const [sw, ne] = bounds;
      if (sw.lat >= ne.lat || sw.lon >= ne.lon || ne.lat - sw.lat > 1 || ne.lon - sw.lon > 1) return;
      areaOutline = new mapgl.Polyline(map, {
        coordinates: [[sw.lon, sw.lat], [ne.lon, sw.lat], [ne.lon, ne.lat],
          [sw.lon, ne.lat], [sw.lon, sw.lat]],
        color: '#1769e0', width: 3, renderingMode: '2d', zIndex: 2,
        interactive: false,
      });
      const container = document.getElementById('map');
      const w = container.clientWidth, h = container.clientHeight;
      const compact = w >= 480 && h < 420;
      map.fitBounds({ southWest: [sw.lon, sw.lat], northEast: [ne.lon, ne.lat] }, {
        skipMapPadding: true,
        padding: compact
          ? { top: 144, bottom: 80, left: 24, right: Math.min(400, Math.max(240, w * .48)) + 32 }
          : { top: Math.min(180, h * .25), bottom: Math.min(360, h * .46), left: 24, right: 88 },
      });
    },
    setCenter(p) {
      if (map && !dead && point(p)) map.setCenter([p.lon, p.lat], { animate: false });
    },
    setView(p, zoom = 17) {
      if (map && !dead && point(p) && Number.isFinite(zoom)) {
        map.setCenter([p.lon, p.lat], { animate: false });
        map.setZoom(Math.max(11, Math.min(20, zoom)), { animate: false });
      }
    },
    zoomBy(delta) {
      if (map && !dead && Number.isFinite(delta) && Math.abs(delta) <= 2) {
        map.setZoom(Math.max(11, Math.min(20, map.getZoom() + delta)), { animate: false });
      }
    },
    dispose() { dead = true; destroy(); },

    trace() { return trace ? { ...trace } : {}; },
    snapshot() { return { ready: ready && !dead, styleLoaded,
      canvasWidth: map?.getCanvas()?.width ?? 0,
      canvasHeight: map?.getCanvas()?.height ?? 0,
      immersiveRoads: !!map?.getStyleState().immersiveRoadsOn,
      markerCount: dead ? 0 : Object.keys(markers).length,
      intersectionCount: dead ? 0 : intersectionMarkers.length,
      resultCount: dead ? 0 : resultMarkers.length,
      hasGeometry: !dead && !!polyline, hasAreaOutline: !dead && !!areaOutline, ...counts }; },
  };
  window.addEventListener('offline', () => {
    if (!ready) fail('offline');
  });




  const script = document.createElement('script');
  script.src = 'https://mapgl.2gis.com/api/js/v1';
  script.onload = () => send({ type: 'sdk_loaded' });
  script.onerror = () => fail('network');
  document.head.appendChild(script);
})();
