// Regression test for web/viewer.js animation state handling.
//
// model-viewer only plays one clip at a time, so the viewer evaluates each
// GLB track directly. This checks that trunk + doors keep independent state,
// that closing from mid-flight reverses without restarting, and that RESET
// closes every open group.
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const root = path.resolve(__dirname, '..');
let now = 1000;
let rafQueue = [];
let rafId = 1;

function clock() { return now; }
function raf(cb) { const id = rafId++; rafQueue.push({id, cb}); return id; }
function caf(id) { rafQueue = rafQueue.filter(q => q.id !== id); }
function runFrame(dtMs) {
  now += dtMs;
  const q = rafQueue; rafQueue = [];
  for (const item of q) item.cb(now);
}

function makeClip(name, dur, nodeName, prop = 'quaternion') {
  return {
    name,
    duration: dur,
    tracks: [{
      name: `${nodeName}.${prop}`,
      times: [0, dur],
      createInterpolant() {
        return { evaluate(t) { const p = Math.min(1, t / dur); return [p, p, p, p]; } };
      },
    }],
  };
}

const nodes = {};
function makeNode(name) {
  const n = {
    name,
    quaternion: { arr: [0, 0, 0, 0], fromArray(a) { this.arr = a.slice(); } },
    position: { arr: [0, 0, 0], fromArray(a) { this.arr = a.slice(); } },
    scale: { arr: [1, 1, 1], fromArray(a) { this.arr = a.slice(); } },
  };
  nodes[name] = n;
  return n;
}
['Trunk_Spatial', 'Door_LF_Spatial', 'Door_LR_Spatial', 'Window_LF_Spatial',
 'Window_LR_Spatial', 'Door_LF_Mirror_Spatial', 'Hood_Spatial',
 'Door_RF_Spatial', 'Door_RR_Spatial', 'Window_RF_Spatial', 'Window_RR_Spatial',
 'Door_RF_Mirror_Spatial', 'Charge_Cap_Spatial'].forEach(makeNode);

const clips = [
  makeClip('TrunkAnimation', 1.5, 'Trunk_Spatial'),
  makeClip('HoodAnimation', 1.5, 'Hood_Spatial'),
  makeClip('LFDoorAnimation', 1.5, 'Door_LF_Spatial'),
  makeClip('LRDoorAnimation', 1.5, 'Door_LR_Spatial'),
  makeClip('RFDoorAnimation', 1.5, 'Door_RF_Spatial'),
  makeClip('RRDoorAnimation', 1.5, 'Door_RR_Spatial'),
  makeClip('LFDoorMirrorAnimation', 1.0, 'Door_LF_Mirror_Spatial'),
  makeClip('RFDoorMirrorAnimation', 1.0, 'Door_RF_Mirror_Spatial'),
  makeClip('LFWindowAnimation', 1.5, 'Window_LF_Spatial', 'position'),
  makeClip('LRWindowAnimation', 1.5, 'Window_LR_Spatial', 'position'),
  makeClip('RFWindowAnimation', 1.5, 'Window_RF_Spatial', 'position'),
  makeClip('RRWindowAnimation', 1.5, 'Window_RR_Spatial', 'position'),
  makeClip('ChargeportAnimation', 1.5, 'Charge_Cap_Spatial'),
];

const scene = {
  isObject3D: true,
  mixers: [{}],
  animations: clips,
  queueRender() { this.renders = (this.renders || 0) + 1; },
  getObjectByName(name) { return nodes[name] || null; },
};
const symbols = [Symbol('scene')];
const el = {
  loaded: true,
  availableAnimations: clips.map(c => c.name),
  paused: true,
  pause() {},
  getAttribute() { return null; },
  setAttribute() {},
  addEventListener() {},
  style: {},
};
el[symbols[0]] = scene;

const sandbox = {
  console,
  performance: { now: clock },
  requestAnimationFrame: raf,
  cancelAnimationFrame: caf,
  setInterval,
  clearInterval,
  Date, Math, Object, Array, String, Number, JSON, isFinite,
  document: {
    querySelector(sel) { return sel === 'model-viewer' ? el : null; },
  },
};
sandbox.window = sandbox;
sandbox.globalThis = sandbox;

const code = fs.readFileSync(path.join(root, 'web/viewer.js'), 'utf8');
vm.runInNewContext(code, sandbox, { filename: 'viewer.js' });
const api = sandbox.studioViewer;
if (!api) throw new Error('studioViewer missing');

// Open trunk and left doors together.
let r = api.toggleAnimation('trunk');
if (!r.ok || !r.open) throw new Error('trunk did not open');
r = api.toggleAnimation('doorsLeft');
if (!r.ok || !r.open) throw new Error('doorsLeft did not open');
for (let i = 0; i < 19; i++) runFrame(16); // ~0.3 s at 60 fps
const st = el.__wrapAnim.groups;
if (!(st.trunk.progress > 0.15 && st.doorsLeft.progress > 0.15)) {
  throw new Error('groups did not advance: ' + JSON.stringify(st));
}
const trunkMu = nodes.Trunk_Spatial.quaternion.arr[0];
const doorMu = nodes.Door_LF_Spatial.quaternion.arr[0];
if (!(trunkMu > 0.1 && doorMu > 0.1)) {
  throw new Error('poses not applied: trunk=' + trunkMu + ' door=' + doorMu);
}
// Closing trunk mid-flight keeps the door state and progress.
const doorBefore = st.doorsLeft.progress;
api.toggleAnimation('trunk');
for (let i = 0; i < 13; i++) runFrame(16);
if (st.trunk.open !== false || !(st.trunk.progress < 0.5)) throw new Error('trunk should close from current position');
if (st.doorsLeft.open !== true || !(st.doorsLeft.progress > doorBefore)) throw new Error('door should keep opening');
// Finish everything.
for (let i = 0; i < 120; i++) runFrame(16);
if (st.trunk.progress !== 0 || st.trunk.active) throw new Error('trunk did not settle closed');
if (st.doorsLeft.progress !== 1 || st.doorsLeft.active) throw new Error('doors did not settle open');
// Reset closes everything without touching the open target of a fresh group.
api.resetAnimations();
if (st.doorsLeft.open || st.doorsLeft.progress !== 0) throw new Error('reset did not close');
if (nodes.Door_LF_Spatial.quaternion.arr[0] !== 0) throw new Error('reset did not restore pose');
// Toggle twice quickly: open then close before it finishes should reverse from current progress.
api.toggleAnimation('frunk');
for (let i = 0; i < 19; i++) runFrame(16);
const hoodMid = st.frunk.progress;
api.toggleAnimation('frunk');
for (let i = 0; i < 7; i++) runFrame(16);
if (st.frunk.open !== false || !(st.frunk.progress < hoodMid)) throw new Error('quick toggle did not reverse smoothly');
// animationInfo reports remembered targets.
console.log('PASS', JSON.stringify({trunkMu, doorMu, doorBefore, hoodMid, open: api.animationInfo().open}));

// Synthetic charge fallback: Cybertruck has no charge clip but has Charge_Cap_Spatial.
const cyberNodes = {};
function makeNode2(name) {
  const n = {
    name,
    quaternion: { arr: [0,0,0,1], toArray() { return this.arr.slice(); }, fromArray(a){ this.arr=a.slice(); } },
    position: { arr:[0,0,0], toArray(){return this.arr.slice();}, fromArray(a){ this.arr=a.slice(); } },
    scale: { arr:[1,1,1], toArray(){return this.arr.slice();}, fromArray(a){ this.arr=a.slice(); } },
  }; cyberNodes[name]=n; return n;
}
makeNode2('Cybertruck'); makeNode2('Charge_Cap_Spatial');
const cyberScene = {
  isObject3D:true, mixers:[{}], animations:[],
  queueRender(){ this.renders=(this.renders||0)+1; }, getObjectByName(name){ return cyberNodes[name]||null; }
};
const cyberEl = { loaded:true, availableAnimations:[], pause(){}, getAttribute(){return null;}, setAttribute(){}, addEventListener(){}, style:{} };
cyberEl[symbols[0]] = cyberScene;
sandbox.document.querySelector = (sel)=> sel==='model-viewer' ? cyberEl : null;
let cr = api.toggleAnimation('charge');
if (!cr.ok || !cr.open) throw new Error('synthetic charge did not open: '+JSON.stringify(cr));
for (let i=0;i<120;i++) runFrame(16);
const cg = cyberEl.__wrapAnim.groups.charge;
if (!cg || cg.progress !== 1) throw new Error('synthetic charge did not settle open: '+JSON.stringify(cg));
if (cyberNodes.Charge_Cap_Spatial.quaternion.arr[3] === 1) throw new Error('synthetic charge did not move node');


console.log('PASS-CHARGE', JSON.stringify({open:cg.open, progress:cg.progress, q:cyberNodes.Charge_Cap_Spatial.quaternion.arr.slice(0,4)}));
