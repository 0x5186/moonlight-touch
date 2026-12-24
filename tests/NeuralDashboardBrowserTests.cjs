const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../Limelight/ViewControllers/NeuralPerformanceDashboard.h'), 'utf8');
const html = source.split('static NSString *NeuralDashboardHTML(void) {')[1].split('\n}')[0]
  .match(/"(?:[^"\\]|\\.)*"/g).map(s => JSON.parse(s)).join('');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
const handlers = () => ({
  events: {}, addEventListener(name, fn) { this.events[name] = fn; }
});
const el = () => ({
  ...handlers(), children: [], attrs: {}, textContent: '', disabled: false,
  append(...items) { this.children.push(...items); }, replaceChildren() { this.children = []; },
  setAttribute(name, val) { this.attrs[name] = val; }
});
const ids = Object.fromEntries([...html.matchAll(/id="([\w-]+)"/g)].map(m => [m[1], el()]));
let arcs = 0;
const ctx = { clearRect() { arcs = 0; }, beginPath() {}, moveTo() {}, lineTo() {}, stroke() {}, strokeRect() {}, arc() { arcs++; }, fill() {} };
Object.assign(ids.view, { width: 800, height: 450, getContext: () => ctx, getBoundingClientRect: () => ({ left: 0, top: 0, width: 800, height: 450 }), focus() {} });
const document = { ...handlers(), getElementById: name => ids[name], createElement: el, hidden: false };
const window = handlers();
let timerId = 0;
const timers = new Map(), requests = [], stash = new Map();
let sample = {status:'Analyse active',capture:58,fps:57,ms:15,age:19,boxes:[[.2,.3,.2,.2]]};
let fail = false;
const sandbox = {
  document, window, location: { pathname: '/abcd/' }, AbortController,
  sessionStorage: { getItem: key => stash.get(key), setItem: (key,v) => stash.set(key,v) },
  setTimeout(fn,ms) {const id=++timerId;timers.set(id,{fn,ms});return id;},
  clearTimeout(id) {timers.delete(id);},
  fetch: async (url, opts) => {requests.push({url,method:opts.method});return {ok:!fail,json:async()=>sample};}
};
const event = data => ({preventDefault(){}, stopPropagation(){}, target:{tagName:'CANVAS'}, ...data});
const flush = () => new Promise(resolve => setImmediate(resolve));
const tick = async () => {const t=[...timers].find(([,v])=>v.ms===1000);assert.ok(t,'poll scheduled at 1s');timers.delete(t[0]);t[1].fn();await flush();};
const clickBox = () => {ids.view.events.mousedown(event({button:0,clientX:240,clientY:270}));window.events.mouseup(event({button:0}));};
const keydown = (code,key) => document.events.keydown(event({code,key}));
const keyup = code => document.events.keyup(event({code}));
const mouse = button => ids.view.events.mousedown(event({button,clientX:240,clientY:270}));
(async () => {
  vm.runInNewContext(script,sandbox);
  await flush();
  assert.equal(ids.fps.textContent,'57.0');
  assert.equal(ids.follow.disabled,true);
  assert.equal(arcs,0);
  clickBox();
  assert.equal(ids.follow.disabled,false);
  ids.follow.onclick();
  assert.equal(arcs,1);
  sample={...sample,boxes:[[.22,.3,.2,.2]]};await tick();
  assert.equal(arcs,1);
  ids.follow.onclick();
  assert.equal(arcs,0);
  mouse(2);assert.equal(arcs,1);
  window.events.mouseup(event({button:2}));assert.equal(arcs,0);
  ids.assign.onclick();keydown('KeyK','k');
  ids.assign.onclick();keydown('KeyJ','j');
  const saved=JSON.parse(stash.get('neural-visual-shortcuts-v1'));
  assert.deepEqual(saved.map(x=>x.id),['mouse:2','key:KeyK','key:KeyJ']);
  ids.assign.onclick();mouse(0);
  mouse(2);mouse(0);assert.equal(arcs,1);
  window.events.mouseup(event({button:2}));assert.equal(arcs,1);
  window.events.mouseup(event({button:0}));assert.equal(arcs,0);
  keydown('KeyK','k');keydown('KeyJ','j');assert.equal(arcs,1);
  keyup('KeyK');assert.equal(arcs,1);keyup('KeyJ');assert.equal(arcs,0);
  keydown('KeyK','k');window.events.blur();assert.equal(arcs,0);
  keydown('KeyJ','j');assert.equal(arcs,1);
  sample={...sample,boxes:[[.22,.3,.2,.2],[.24,.3,.2,.2]]};await tick();
  assert.equal(arcs,0);assert.equal(ids.follow.disabled,true);
  sample={...sample,boxes:[[.2,.3,.2,.2]]};await tick();
  assert.equal(ids.follow.disabled,true,'no automatic reacquisition');
  clickBox();ids.follow.onclick();assert.equal(arcs,1);
  ids.toggle.onclick();assert.equal(arcs,0);assert.equal(ids.follow.disabled,true);
  assert.equal([...timers.values()].some(t=>t.ms===1000),false);
  ids.toggle.onclick();await flush();assert.equal(ids.follow.disabled,true);
  clickBox();ids.follow.onclick();fail=true;await tick();
  assert.equal(arcs,0);assert.equal(ids.follow.disabled,true);
  assert.ok(requests.every(r=>r.url==='/abcd/snapshot' && r.method===undefined),'only GET snapshots');
  console.log('Neural dashboard browser tests passed');
})().catch(err=>{console.error(err);process.exitCode=1;});
