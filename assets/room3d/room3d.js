/* FurniSmart 3D view (v1.26): the plan drawn as a real 3D room with three.js.
 *
 * The app loads this page in a web view and calls showRoom(scene, view) with what the backend
 * sends (room_scene.py): room size, wall and floor colours, doors and windows, and every piece as
 * parts already placed in the room. Plan metres: x along the back wall, y from it towards the
 * side the photo was taken, z up. In three.js: X = x, Z = y, Y = z.
 *
 * One finger turns the room, two fingers zoom; setView('front' | 'left' | 'right') moves the
 * camera to a corner. The walls between the camera and the room are left out ("doll's house"),
 * but they still cast their shadows, so the light does not jump while turning.
 * Messages to the app (channel FurniSmart): ready, nowebgl, error:<text>, shot:<base64 JPEG>.
 */
(function () {
  'use strict';

  function post(m) {
    try { if (window.FurniSmart) window.FurniSmart.postMessage(m); } catch (e) { /* not in the app */ }
  }

  var renderer;
  try {
    renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true });
  } catch (e) {
    post('nowebgl');
    return;
  }
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.setSize(window.innerWidth, window.innerHeight);
  renderer.setClearColor(0x000000, 0);
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  renderer.toneMapping = THREE.NoToneMapping;        // colours as the user picked them
  document.body.appendChild(renderer.domElement);

  var scene = new THREE.Scene();
  var camera = new THREE.PerspectiveCamera(36, window.innerWidth / window.innerHeight, 0.05, 200);
  var root = null;                                   // everything of the room shown now
  var walls = [];                                    // {side, solid: [materials], extras: [objects]}
  var room = { L: 4, W: 3.5, H: 2.6 };
  var dirty = true;

  // ------------------------------------------------------------------ helpers

  function rng(seed) {                               // the same "random" every time
    return function () {
      seed |= 0; seed = seed + 0x6D2B79F5 | 0;
      var t = Math.imul(seed ^ seed >>> 15, 1 | seed);
      t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t;
      return ((t ^ t >>> 14) >>> 0) / 4294967296;
    };
  }

  function rgbOf(hex) {
    var h = String(hex || '#A0A0A0').replace('#', '');
    return [parseInt(h.substr(0, 2), 16), parseInt(h.substr(2, 2), 16), parseInt(h.substr(4, 2), 16)];
  }

  function css(rgb, k, a) {
    var f = function (v) { return Math.max(0, Math.min(255, Math.round(v * k))); };
    return 'rgba(' + f(rgb[0]) + ',' + f(rgb[1]) + ',' + f(rgb[2]) + ',' + (a === undefined ? 1 : a) + ')';
  }

  function canvas(w, h) {
    var c = document.createElement('canvas');
    c.width = w; c.height = h || w;
    return c;
  }

  function texture(c, repeat) {
    var t = new THREE.CanvasTexture(c);
    t.colorSpace = THREE.SRGBColorSpace;
    t.wrapS = t.wrapT = THREE.RepeatWrapping;
    t.anisotropy = Math.min(8, renderer.capabilities.getMaxAnisotropy());
    if (repeat) t.repeat.set(repeat[0], repeat[1]);
    return t;
  }

  // ------------------------------------------------------------------ textures (drawn here, no files)

  var PLANK_TILE_M = 2.4;

  function floorTexture(hex) {
    var PX = 1024, ppm = PX / PLANK_TILE_M, base = rgbOf(hex), r = rng(11);
    var c = canvas(PX), g = c.getContext('2d');
    var rows = Math.round(PX / (0.19 * ppm)), pw = PX / rows;
    g.fillStyle = css(base, 1); g.fillRect(0, 0, PX, PX);
    for (var row = 0; row < rows; row++) {
      var y = row * pw, x = -r() * 1.4 * ppm;
      while (x < PX) {
        var len = (0.9 + r() * 0.9) * ppm, k = 0.9 + r() * 0.17;
        var tint = [base[0] * k, base[1] * (k + (r() - 0.5) * 0.02), base[2] * (k - 0.01)];
        for (var s = -1; s <= 1; s++) {
          var ox = x + s * PX;
          if (ox + len < 0 || ox > PX) continue;
          g.fillStyle = css(tint, 1); g.fillRect(ox, y, len, pw);
          var rr = rng(Math.floor(x * 13 + row * 977));
          for (var n = 0; n < 9; n++) {                // grain
            var gy = y + 2 + rr() * (pw - 4), amp = 1 + rr() * 2.5, ph = rr() * 6;
            g.strokeStyle = css(tint, 0.82, 0.10 + rr() * 0.12); g.lineWidth = 0.6 + rr();
            g.beginPath();
            for (var gx = 0; gx <= len; gx += 16) {
              var yy = gy + Math.sin(gx / (40 + n * 9) + ph) * amp;
              if (gx === 0) g.moveTo(ox + gx, yy); else g.lineTo(ox + gx, yy);
            }
            g.stroke();
          }
          g.fillStyle = css(base, 0.55, 0.55); g.fillRect(ox, y, 1.5, pw);      // end joint
        }
        x += len;
      }
      g.fillStyle = css(base, 0.5, 0.5); g.fillRect(0, y, PX, 1.6);           // long joint
    }
    return texture(c);
  }

  function noiseTexture(size, lo, hi, weave, seed) {
    var c = canvas(size), g = c.getContext('2d'), img = g.createImageData(size, size), r = rng(seed);
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        var v = lo + (hi - lo) * r();
        if (weave) v -= ((x % 4 === 0) || (y % 4 === 0)) ? 0.025 : 0;
        var i = (y * size + x) * 4, b = Math.round(255 * Math.max(0, Math.min(1, v)));
        img.data[i] = img.data[i + 1] = img.data[i + 2] = b; img.data[i + 3] = 255;
      }
    }
    g.putImageData(img, 0, 0);
    return c;
  }

  function grainCanvas() {
    var S = 512, c = canvas(S), g = c.getContext('2d'), img = g.createImageData(S, S), r = rng(5);
    var rough = [];
    for (var k = 0; k < S; k++) rough.push(r());
    for (var y = 0; y < S; y++) {
      for (var x = 0; x < S; x++) {
        var w = x + 9 * Math.sin(y / 61) + 4 * Math.sin(y / 23 + x / 90);
        var v = 0.965 + 0.014 * Math.sin(w / 3.2) + 0.008 * Math.sin(w / 1.3) + 0.016 * (rough[(x * 7 + y) % S] - 0.5);
        var i = (y * S + x) * 4, b = Math.round(255 * Math.min(1, v));
        img.data[i] = img.data[i + 1] = img.data[i + 2] = b; img.data[i + 3] = 255;
      }
    }
    g.putImageData(img, 0, 0);
    return c;
  }

  function softRectTexture(blur) {                     // a blurred dark rectangle (contact shadow)
    var S = 128, c = canvas(S), g = c.getContext('2d'), m = S * blur;
    var grad = function (x0, y0, x1, y1) {
      var gr = g.createLinearGradient(x0, y0, x1, y1);
      gr.addColorStop(0, 'rgba(0,0,0,0)'); gr.addColorStop(1, 'rgba(0,0,0,1)');
      return gr;
    };
    // the product of two ramps, drawn as an alpha mask
    var img = g.createImageData(S, S);
    for (var y = 0; y < S; y++) {
      for (var x = 0; x < S; x++) {
        var ax = Math.min(1, Math.min(x, S - 1 - x) / m), ay = Math.min(1, Math.min(y, S - 1 - y) / m);
        var a = ax * ay; a = a * a * (3 - 2 * a);
        var i = (y * S + x) * 4;
        img.data[i] = img.data[i + 1] = img.data[i + 2] = 0; img.data[i + 3] = Math.round(255 * a);
      }
    }
    g.putImageData(img, 0, 0);
    void grad;
    var t = new THREE.CanvasTexture(c);
    t.colorSpace = THREE.SRGBColorSpace;
    return t;
  }

  function rampTexture() {                             // dark at the bottom, clear at the top
    var c = canvas(4, 64), g = c.getContext('2d'), gr = g.createLinearGradient(0, 64, 0, 0);
    gr.addColorStop(0, 'rgba(0,0,0,1)'); gr.addColorStop(0.5, 'rgba(0,0,0,0.35)'); gr.addColorStop(1, 'rgba(0,0,0,0)');
    g.fillStyle = gr; g.fillRect(0, 0, 4, 64);
    var t = new THREE.CanvasTexture(c);
    t.colorSpace = THREE.SRGBColorSpace;
    return t;
  }

  var FABRIC = texture(noiseTexture(256, 0.9, 1.0, true, 3), [1, 1]);
  FABRIC.repeat.set(7, 7);
  var GRAIN = texture(grainCanvas());
  GRAIN.repeat.set(2.2, 2.2);
  var MATTE = texture(noiseTexture(128, 0.95, 1.0, false, 9));
  MATTE.repeat.set(3, 3);
  var CONTACT = softRectTexture(0.32);
  var RAMP = rampTexture();

  // ------------------------------------------------------------------ environment light (reflections)

  function environment() {
    var env = new THREE.Scene();
    var box = new THREE.Mesh(new THREE.BoxGeometry(12, 6, 12),
      new THREE.MeshStandardMaterial({ color: 0x9a948c, side: THREE.BackSide, roughness: 1 }));
    box.position.y = 3;
    env.add(box);
    var lamp = function (w, h, d, x, y, z, k) {
      var m = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), new THREE.MeshBasicMaterial());
      m.material.color.setScalar(k);
      m.position.set(x, y, z);
      env.add(m);
    };
    lamp(4, 0.1, 4, 0, 5.9, 0, 6);                      // ceiling
    lamp(0.1, 2.5, 3, -5.9, 2.5, 0, 12);                 // a window
    lamp(3, 2, 0.1, 0, 2.5, -5.9, 4);
    env.add(new THREE.PointLight(0xffffff, 40, 0, 2));
    var pm = new THREE.PMREMGenerator(renderer);
    var t = pm.fromScene(env, 0.04).texture;
    pm.dispose();
    return t;
  }
  scene.environment = environment();

  // ------------------------------------------------------------------ materials and shapes

  var materials = {};

  function material(hex, finish) {
    var key = hex + '|' + finish;
    if (materials[key]) return materials[key];
    var c = new THREE.Color(hex), m;
    switch (finish) {
      case 'soft':
      case 'fabric':
        m = new THREE.MeshStandardMaterial({ color: c, map: FABRIC, roughness: 0.96, metalness: 0, envMapIntensity: 0.5 });
        break;
      case 'wood':
        m = new THREE.MeshStandardMaterial({ color: c, map: GRAIN, roughness: 0.55, metalness: 0, envMapIntensity: 0.7 });
        break;
      case 'metal':
        m = new THREE.MeshStandardMaterial({ color: c, roughness: 0.32, metalness: 0.9, envMapIntensity: 1 });
        break;
      case 'dark':
        m = new THREE.MeshStandardMaterial({ color: c, roughness: 0.45, metalness: 0.15, envMapIntensity: 0.8 });
        break;
      case 'glass':
        m = new THREE.MeshStandardMaterial({ color: c, roughness: 0.08, metalness: 0.4, envMapIntensity: 1.2 });
        break;
      case 'leaf':
        m = new THREE.MeshStandardMaterial({ color: c, roughness: 0.75, metalness: 0, flatShading: true, envMapIntensity: 0.4 });
        break;
      default:
        m = new THREE.MeshStandardMaterial({ color: c, map: MATTE, roughness: 0.85, metalness: 0, envMapIntensity: 0.5 });
    }
    materials[key] = m;
    return m;
  }

  /** A box w (x) by h (y) by d (z) with rounded edges of radius r. */
  function roundedBox(w, h, d, r) {
    r = Math.min(r, w / 2 - 0.001, h / 2 - 0.001, d / 2 - 0.001);
    if (!(r > 0.004)) return new THREE.BoxGeometry(w, h, d);
    var b = r * 0.5, rc = r * 0.5, sw = w - 2 * b, sd = d - 2 * b, x = -sw / 2, y = -sd / 2;
    var s = new THREE.Shape();
    s.moveTo(x + rc, y);
    s.lineTo(x + sw - rc, y); s.quadraticCurveTo(x + sw, y, x + sw, y + rc);
    s.lineTo(x + sw, y + sd - rc); s.quadraticCurveTo(x + sw, y + sd, x + sw - rc, y + sd);
    s.lineTo(x + rc, y + sd); s.quadraticCurveTo(x, y + sd, x, y + sd - rc);
    s.lineTo(x, y + rc); s.quadraticCurveTo(x, y, x + rc, y);
    var g = new THREE.ExtrudeGeometry(s, {
      depth: Math.max(h - 2 * b, 0.001), bevelEnabled: true, bevelThickness: b, bevelSize: b,
      bevelSegments: 3, curveSegments: 5,
    });
    g.rotateX(-Math.PI / 2);
    g.center();
    return g;
  }

  var RADIUS = { soft: 0.06, fabric: 0.03, wood: 0.008, dark: 0.006, matte: 0.005, metal: 0.004, glass: 0.008 };

  function partMesh(p, type) {
    var w = p.x1 - p.x0, d = p.y1 - p.y0, h = p.z1 - p.z0;
    var cx = (p.x0 + p.x1) / 2, cz = (p.y0 + p.y1) / 2, cy = (p.z0 + p.z1) / 2;
    if (w <= 0 || d <= 0 || h <= 0) return null;
    var mat = material(p.colour, p.finish), mesh;
    if (p.finish === 'leaf') {                         // a clump of leaves
      var grp = new THREE.Group(), r = rng(Math.round((cx * 31 + cz * 17 + cy * 7) * 100));
      for (var k = 0; k < 7; k++) {
        var s = 0.32 + r() * 0.22;
        var leaf = new THREE.Mesh(new THREE.IcosahedronGeometry(1, 1), mat);
        leaf.scale.set(w * s, h * (0.45 + r() * 0.25), d * s);
        var a = r() * Math.PI * 2, rad = 0.22 + r() * 0.2;
        leaf.position.set(cx + Math.cos(a) * w * rad, cy + (r() - 0.4) * h * 0.35, cz + Math.sin(a) * d * rad);
        leaf.rotation.set(r(), r() * 3, r());
        leaf.castShadow = true;
        grp.add(leaf);
      }
      return grp;
    }
    if (p.round) {
      var shade = type === 'lamp' && p.finish === 'fabric';
      var geo = shade ? new THREE.CylinderGeometry(0.72, 1, 1, 40, 1, true)
        : new THREE.CylinderGeometry(type === 'potted plant' && p.z0 < 0.05 ? 1 : 1, type === 'potted plant' && p.z0 < 0.05 ? 0.78 : 1, 1, 40);
      if (shade) {
        mat = mat.clone();
        mat.side = THREE.DoubleSide;
        mat.emissive = new THREE.Color(0xffd7a0);
        mat.emissiveIntensity = 0.45;
        mat.transparent = true;
        mat.opacity = 0.96;
      }
      mesh = new THREE.Mesh(geo, mat);
      mesh.scale.set(w / 2, h, d / 2);
    } else {
      mesh = new THREE.Mesh(roundedBox(w, h, d, RADIUS[p.finish] || 0.005), mat);
    }
    mesh.position.set(cx, cy, cz);
    mesh.castShadow = type !== 'rug';
    mesh.receiveShadow = true;
    return mesh;
  }

  // ------------------------------------------------------------------ the room

  function addSolid(wall, group, mesh) {               // hidden walls still cast their shadows
    mesh.material = mesh.material.clone();
    wall.solid.push(mesh.material);
    mesh.castShadow = true;
    mesh.receiveShadow = true;
    group.add(mesh);
    return mesh;
  }

  function addExtra(wall, group, obj) {
    wall.extras.push(obj);
    group.add(obj);
    return obj;
  }

  function box(w, h, d, mat) {
    return new THREE.Mesh(new THREE.BoxGeometry(w, h, d), mat);
  }

  var DOOR = [0, 2.05], WINDOW = [0.9, 2.2], WALL_T = 0.12;

  /** One wall as boxes around its doors and windows, in a frame where the wall runs along +X
   * from 0 to `len`, its inside face at z = 0 facing +Z. */
  function buildWall(side, len, openings, wallHex) {
    var wall = { side: side, solid: [], extras: [] };
    var g = new THREE.Group();
    var H = room.H;
    var face = new THREE.MeshStandardMaterial({ color: new THREE.Color(wallHex), map: MATTE, roughness: 0.92, envMapIntensity: 0.45 });
    var cut = new THREE.MeshStandardMaterial({ color: new THREE.Color(wallHex).multiplyScalar(0.72), roughness: 1 });
    var holes = openings.map(function (o) {
      var z = o.kind === 'door' ? DOOR : WINDOW;
      var a = Math.max(0.05, Math.min(o.offset_m, len - 0.1));
      return { kind: o.kind, a: a, b: Math.min(len - 0.02, a + o.width_m), z0: z[0], z1: z[1] };
    }).sort(function (p, q) { return p.a - q.a; });

    function slab(a, b, z0, z1) {
      if (b - a < 0.005 || z1 - z0 < 0.005) return;
      var extraL = a <= 0 ? WALL_T : 0, extraR = b >= len ? WALL_T : 0;     // the corners
      var m = new THREE.Mesh(new THREE.BoxGeometry(b - a + extraL + extraR, z1 - z0, WALL_T),
        [face, face, cut, face, face, face]);
      m.position.set((a + b) / 2 + (extraR - extraL) / 2, (z0 + z1) / 2, -WALL_T / 2);
      m.material = m.material.map(function (x) { return x.clone(); });
      m.material.forEach(function (x) { wall.solid.push(x); });
      m.castShadow = true; m.receiveShadow = true;
      g.add(m);
    }
    var x = 0;
    holes.forEach(function (h) {
      if (h.a < x) return;
      slab(x, h.a, 0, H);
      slab(h.a, h.b, 0, h.z0);
      slab(h.a, h.b, h.z1, H);
      x = h.b;
    });
    slab(x, len, 0, H);

    var trim = new THREE.MeshStandardMaterial({ color: 0xF4F1EA, roughness: 0.6 });
    // skirting board, not across doors
    var sx = 0;
    holes.concat([{ kind: 'end', a: len, b: len }]).forEach(function (h) {
      var end = h.kind === 'door' || h.kind === 'end' ? h.a : null;
      if (end === null) return;
      if (end - sx > 0.02) {
        var sk = addSolid(wall, g, box(end - sx, 0.08, 0.014, trim));
        sk.position.set((sx + end) / 2, 0.04, 0.007);
      }
      sx = h.b;
    });

    holes.forEach(function (h) {
      var w = h.b - h.a, mid = (h.a + h.b) / 2, hh = h.z1 - h.z0;
      var frame = function (fw, fh, px, py) {
        var f = addSolid(wall, g, box(fw, fh, WALL_T + 0.03, trim));
        f.position.set(px, py, -WALL_T / 2);
      };
      frame(0.05, hh + 0.05, h.a - 0.025, h.z0 + hh / 2);
      frame(0.05, hh + 0.05, h.b + 0.025, h.z0 + hh / 2);
      frame(w + 0.1, 0.05, mid, h.z1 + 0.025);
      if (h.kind === 'window') {
        var sill = addSolid(wall, g, box(w + 0.16, 0.035, WALL_T + 0.08, trim));
        sill.position.set(mid, h.z0 - 0.017, -WALL_T / 2 + 0.03);
        var bar = addSolid(wall, g, box(0.035, hh, 0.04, trim));
        bar.position.set(mid, h.z0 + hh / 2, -WALL_T / 2);
        var glass = new THREE.Mesh(new THREE.PlaneGeometry(w, hh), new THREE.MeshStandardMaterial({
          color: 0xdfeef7, roughness: 0.05, metalness: 0.1, transparent: true, opacity: 0.18, depthWrite: false,
        }));
        glass.position.set(mid, h.z0 + hh / 2, -WALL_T / 2);
        addExtra(wall, g, glass);
        var sky = new THREE.Mesh(new THREE.PlaneGeometry(w, hh), new THREE.MeshBasicMaterial({ color: 0xeef5fb }));
        sky.position.set(mid, h.z0 + hh / 2, -WALL_T + 0.004);
        addExtra(wall, g, sky);
      } else {
        var leaf = addSolid(wall, g, box(w, hh, 0.04, new THREE.MeshStandardMaterial({
          color: 0xEDE7DC, map: GRAIN, roughness: 0.5, envMapIntensity: 0.6,
        })));
        leaf.position.set(mid, h.z0 + hh / 2, -WALL_T / 2);
        var knob = addSolid(wall, g, box(0.12, 0.02, 0.05, material('#9A9A9A', 'metal')));
        knob.position.set(h.b - 0.12, 1.0, -WALL_T / 2 + 0.04);
      }
    });

    // soft dark where the wall meets the floor (light does not reach corners)
    var ao = new THREE.Mesh(new THREE.PlaneGeometry(len, 0.45), new THREE.MeshBasicMaterial({
      map: RAMP, color: 0x000000, transparent: true, opacity: 0.16, depthWrite: false,
    }));
    ao.position.set(len / 2, 0.225, 0.002);
    addExtra(wall, g, ao);
    var aof = new THREE.Mesh(new THREE.PlaneGeometry(len, 0.5), ao.material.clone());
    aof.material.opacity = 0.14;
    aof.rotation.x = -Math.PI / 2;
    aof.rotation.z = Math.PI;
    aof.position.set(len / 2, 0.003, 0.25);
    addExtra(wall, g, aof);

    // place the wall frame in the room
    var L = room.L, W = room.W;
    if (side === 'top') { g.position.set(0, 0, 0); }
    if (side === 'bottom') { g.rotation.y = Math.PI; g.position.set(L, 0, W); }
    if (side === 'left') { g.rotation.y = Math.PI / 2; g.position.set(0, 0, W); }
    if (side === 'right') { g.rotation.y = -Math.PI / 2; g.position.set(L, 0, 0); }
    walls.push(wall);
    return g;
  }

  function contactShadow(p) {
    var pad = 0.22, w = p.width_m + pad, d = p.depth_m + pad;
    var strength = { rug: 0, lamp: 0.25, 'potted plant': 0.3, chair: 0.3 }[p.type];
    if (strength === 0) return null;
    var m = new THREE.Mesh(new THREE.PlaneGeometry(w, d), new THREE.MeshBasicMaterial({
      map: CONTACT, color: 0x000000, transparent: true, opacity: strength || 0.38, depthWrite: false,
    }));
    m.rotation.x = -Math.PI / 2;
    m.position.set(p.x_m + p.width_m / 2, 0.004, p.y_m + p.depth_m / 2);
    m.renderOrder = 1;
    return m;
  }

  function lights(data) {
    var g = new THREE.Group(), L = room.L, W = room.W;
    g.add(new THREE.HemisphereLight(0xfffbf4, new THREE.Color(data.floor).lerp(new THREE.Color(0xffffff), 0.5), 1.7));
    var sun = new THREE.DirectionalLight(0xfff3e6, 1.9);
    var win = (data.openings || []).filter(function (o) { return o.kind === 'window'; })[0];
    var from, to;
    if (win) {
      var c = win.offset_m + win.width_m / 2;
      if (win.wall === 'top') { from = [c - 0.6, 5.6, -2.6]; to = [c, 0, W * 0.6]; }
      else if (win.wall === 'bottom') { from = [c + 0.6, 5.6, W + 2.6]; to = [c, 0, W * 0.4]; }
      else if (win.wall === 'left') { from = [-2.6, 5.6, c + 0.6]; to = [L * 0.6, 0, c]; }
      else { from = [L + 2.6, 5.6, c - 0.6]; to = [L * 0.4, 0, c]; }
    } else {
      from = [L * 0.2, 7, W * 0.15]; to = [L * 0.55, 0, W * 0.6];
    }
    sun.position.set(from[0], from[1], from[2]);
    sun.target.position.set(to[0], to[1], to[2]);
    sun.castShadow = true;
    sun.shadow.mapSize.set(2048, 2048);
    var span = Math.max(L, W) * 1.1 + 1;
    var sc = sun.shadow.camera;
    sc.left = -span; sc.right = span; sc.top = span; sc.bottom = -span; sc.near = 0.5; sc.far = 25;
    sun.shadow.bias = -0.0004;
    sun.shadow.normalBias = 0.02;
    g.add(sun); g.add(sun.target);
    return g;
  }

  function build(data) {
    if (root) {
      scene.remove(root);
      root.traverse(function (o) { if (o.geometry) o.geometry.dispose(); });
    }
    walls = [];
    room = { L: data.length_m, W: data.width_m, H: data.height_m || 2.6 };
    var L = room.L, W = room.W;
    root = new THREE.Group();

    // floor, with a plinth under the walls
    var ft = floorTexture(data.floor);
    ft.repeat.set(L / PLANK_TILE_M, W / PLANK_TILE_M);
    var floorMat = new THREE.MeshStandardMaterial({ map: ft, roughness: 0.5, metalness: 0, envMapIntensity: 0.6 });
    var floor = new THREE.Mesh(new THREE.BoxGeometry(L, 0.05, W), floorMat);
    floor.position.set(L / 2, -0.025, W / 2);
    floor.receiveShadow = true;
    root.add(floor);
    var plinth = box(L + 2 * WALL_T, 0.12, W + 2 * WALL_T,
      new THREE.MeshStandardMaterial({ color: new THREE.Color(data.wall).multiplyScalar(0.3), roughness: 1 }));
    plinth.position.set(L / 2, -0.11, W / 2);
    root.add(plinth);
    var ground = new THREE.Mesh(new THREE.PlaneGeometry(L * 2.2 + 3, W * 2.2 + 3), new THREE.MeshBasicMaterial({
      map: softRectTexture(0.5), color: 0x000000, transparent: true, opacity: 0.22, depthWrite: false,
    }));
    ground.rotation.x = -Math.PI / 2;
    ground.position.set(L / 2, -0.17, W / 2);
    root.add(ground);

    ['top', 'bottom', 'left', 'right'].forEach(function (side) {
      var len = side === 'top' || side === 'bottom' ? L : W;
      var mine = (data.openings || []).filter(function (o) { return o.wall === side; }).map(function (o) {
        // offsets run left to right on top/bottom and top to bottom on left/right; the
        // bottom and left walls are built turned round, so they count from the other end
        if (side === 'bottom' || side === 'left') {
          return { kind: o.kind, offset_m: len - o.offset_m - o.width_m, width_m: o.width_m };
        }
        return o;
      });
      root.add(buildWall(side, len, mine, data.wall));
    });

    (data.pieces || []).forEach(function (p) {
      var g = new THREE.Group();
      p.parts.forEach(function (part) {
        var m = partMesh(part, p.type);
        if (m) g.add(m);
      });
      var cs = contactShadow(p);
      if (cs) g.add(cs);
      if (p.type === 'lamp') {
        var top = Math.max.apply(null, p.parts.map(function (q) { return q.z1; }));
        var bulb = new THREE.PointLight(0xffd29a, 1.6, 3.2, 2);
        bulb.position.set(p.x_m + p.width_m / 2, top - 0.15, p.y_m + p.depth_m / 2);
        g.add(bulb);
      }
      root.add(g);
    });
    root.add(lights(data));
    scene.add(root);
    dirty = true;
  }

  // ------------------------------------------------------------------ camera

  var view = { theta: 0, phi: 0.98, dist: 8 };
  var anim = null;
  var PRESETS = { front: 0, left: -0.72, right: 0.72 };
  var lastPreset = 'front';
  var touched = false;                               // the user turned or zoomed the room

  /** How far the camera must be (seen from `theta`, `phi`) for the whole room to fit the picture. */
  function fitDistance(theta, phi) {
    if (theta === undefined) theta = view.theta;
    if (phi === undefined) phi = view.phi;
    var t = target(), probe = camera.clone(), corners = [];
    [-WALL_T, room.L + WALL_T].forEach(function (x) {
      [-WALL_T, room.W + WALL_T].forEach(function (z) {
        [-0.17, room.H].forEach(function (y) { corners.push(new THREE.Vector3(x, y, z)); });
      });
    });
    var tx = Math.tan(Math.atan(Math.tan(camera.fov * Math.PI / 360) * camera.aspect)), ty = Math.tan(camera.fov * Math.PI / 360);
    var fits = function (d) {
      var s = Math.sin(phi);
      probe.position.set(t.x + d * s * Math.sin(theta), t.y + d * Math.cos(phi), t.z + d * s * Math.cos(theta));
      probe.lookAt(t);
      probe.updateMatrixWorld();
      var inv = probe.matrixWorldInverse;
      return corners.every(function (c) {
        var p = c.clone().applyMatrix4(inv);
        return p.z < -0.1 && Math.abs(p.x / p.z) <= tx * 0.94 && Math.abs(p.y / p.z) <= ty * 0.94;
      });
    };
    var lo = 1, hi = 60;
    for (var k = 0; k < 30; k++) {
      var mid = (lo + hi) / 2;
      if (fits(mid)) hi = mid; else lo = mid;
    }
    return hi;
  }

  function target() {
    return new THREE.Vector3(room.L / 2, 0.55, room.W / 2);
  }

  function place() {
    var t = target(), s = Math.sin(view.phi);
    camera.position.set(t.x + view.dist * s * Math.sin(view.theta), t.y + view.dist * Math.cos(view.phi),
      t.z + view.dist * s * Math.cos(view.theta));
    camera.lookAt(t);
    var p = camera.position;
    walls.forEach(function (w) {
      var hide = (w.side === 'top' && p.z < -0.05) || (w.side === 'bottom' && p.z > room.W + 0.05)
        || (w.side === 'left' && p.x < -0.05) || (w.side === 'right' && p.x > room.L + 0.05);
      w.solid.forEach(function (m) { m.colorWrite = !hide; m.depthWrite = !hide; });
      w.extras.forEach(function (o) { o.visible = !hide; });
    });
  }

  function clamp() {
    view.phi = Math.max(0.3, Math.min(1.32, view.phi));
    var d0 = fitDistance(PRESETS[lastPreset], 0.98);
    view.dist = Math.max(d0 * 0.42, Math.min(d0 * 1.5, view.dist));
  }

  function goTo(name, animate) {
    lastPreset = PRESETS[name] === undefined ? 'front' : name;
    touched = false;
    var to = { theta: PRESETS[lastPreset], phi: 0.98, dist: fitDistance(PRESETS[lastPreset], 0.98) };
    if (!animate) {
      view = to; dirty = true;
      return;
    }
    var from = { theta: view.theta, phi: view.phi, dist: view.dist };
    var turn = to.theta - from.theta;
    turn = Math.atan2(Math.sin(turn), Math.cos(turn));
    anim = { from: from, to: { theta: from.theta + turn, phi: to.phi, dist: to.dist }, t0: performance.now(), ms: 650 };
  }

  // touch: one finger turns, two zoom; a double tap goes back to the corner chosen last
  var pointers = {}, pinch = null, lastTap = 0;
  var el = renderer.domElement;
  el.addEventListener('pointerdown', function (e) {
    el.setPointerCapture(e.pointerId);
    pointers[e.pointerId] = { x: e.clientX, y: e.clientY };
    anim = null;
    touched = true;
    var ids = Object.keys(pointers);
    if (ids.length === 2) {
      var a = pointers[ids[0]], b = pointers[ids[1]];
      pinch = { d: Math.hypot(a.x - b.x, a.y - b.y), dist: view.dist };
    }
    var now = performance.now();
    if (ids.length === 1 && now - lastTap < 300) goTo(lastPreset, true);
    lastTap = now;
  });
  el.addEventListener('pointermove', function (e) {
    var p = pointers[e.pointerId];
    if (!p) return;
    var ids = Object.keys(pointers);
    if (ids.length === 1) {
      view.theta -= (e.clientX - p.x) * 0.008;
      view.phi -= (e.clientY - p.y) * 0.006;
    }
    p.x = e.clientX; p.y = e.clientY;
    if (ids.length === 2 && pinch) {
      var a = pointers[ids[0]], b = pointers[ids[1]];
      var d = Math.hypot(a.x - b.x, a.y - b.y);
      if (d > 10) view.dist = pinch.dist * pinch.d / d;
    }
    clamp();
    dirty = true;
  });
  function up(e) {
    delete pointers[e.pointerId];
    if (Object.keys(pointers).length < 2) pinch = null;
  }
  el.addEventListener('pointerup', up);
  el.addEventListener('pointercancel', up);
  el.addEventListener('wheel', function (e) {
    view.dist *= Math.exp(e.deltaY * 0.001);
    touched = true;
    clamp();
    dirty = true;
    e.preventDefault();
  }, { passive: false });

  window.addEventListener('resize', function () {
    renderer.setSize(window.innerWidth, window.innerHeight);
    camera.aspect = window.innerWidth / Math.max(1, window.innerHeight);
    camera.updateProjectionMatrix();
    if (!touched && !anim) {
      view.dist = fitDistance();                       // the page got its size: fit the room again
    }
    clamp();
    dirty = true;
  });

  function frame(now) {
    requestAnimationFrame(frame);
    if (anim) {
      var k = Math.min(1, (now - anim.t0) / anim.ms), e = k < 0.5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2;
      view.theta = anim.from.theta + (anim.to.theta - anim.from.theta) * e;
      view.phi = anim.from.phi + (anim.to.phi - anim.from.phi) * e;
      view.dist = anim.from.dist + (anim.to.dist - anim.from.dist) * e;
      if (k >= 1) anim = null;
      dirty = true;
    }
    if (!dirty || !root) return;
    place();
    renderer.render(scene, camera);
    dirty = false;
  }
  requestAnimationFrame(frame);

  // ------------------------------------------------------------------ what the app calls

  window.showRoom = function (data, name) {
    try {
      build(typeof data === 'string' ? JSON.parse(data) : data);
      camera.aspect = window.innerWidth / Math.max(1, window.innerHeight);
      camera.updateProjectionMatrix();
      goTo(name || 'front', false);
      place();
      renderer.render(scene, camera);
      post('ready');
    } catch (e) {
      post('error:' + (e && e.message ? e.message : e));
    }
  };
  window.setView = function (name) { goTo(name, true); };

  /**
   * A picture for the report (v1.28): the room as seen now (same direction and zoom), drawn at
   * w × h on the page's background, sent as "shot:<base64 JPEG>" ("shot:" alone if it failed).
   * It is drawn and read in one go, so the view on screen does not change.
   */
  window.snapshot = function (w, h) {
    if (!root) { post('shot:'); return; }
    w = w || 1400; h = h || 1000;
    var saved = { theta: view.theta, phi: view.phi, dist: view.dist };
    var aspect = camera.aspect, ratio = renderer.getPixelRatio();
    var url = '';
    try {
      var zoom = view.dist / fitDistance();            // how far the user zoomed from "whole room"
      renderer.setPixelRatio(1);
      renderer.setSize(w, h, false);
      camera.aspect = w / h;
      camera.updateProjectionMatrix();
      view.dist = fitDistance() * zoom;
      place();
      renderer.render(scene, camera);
      var c = document.createElement('canvas');
      c.width = w; c.height = h;
      var g = c.getContext('2d');
      var bg = g.createRadialGradient(w / 2, h * 0.4, 0, w / 2, h * 0.4, Math.max(w, h) * 0.75);
      bg.addColorStop(0, '#FBFAF8'); bg.addColorStop(0.75, '#ECE9E3'); bg.addColorStop(1, '#E4E0D9');
      g.fillStyle = bg;
      g.fillRect(0, 0, w, h);
      g.drawImage(renderer.domElement, 0, 0, w, h);
      url = c.toDataURL('image/jpeg', 0.88);
    } catch (e) {
      url = '';
    }
    renderer.setPixelRatio(ratio);
    renderer.setSize(window.innerWidth, window.innerHeight);
    camera.aspect = aspect;
    camera.updateProjectionMatrix();
    view = saved;
    place();
    renderer.render(scene, camera);
    var comma = url.indexOf(',');
    post('shot:' + (comma > 0 ? url.substring(comma + 1) : ''));
  };
  post('loaded');
})();
