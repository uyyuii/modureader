import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const load = async name => {
  const source = await readFile(new URL(`../assets/foliate-js/src/${name}.js`, import.meta.url), 'utf8');
  return import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`);
};
const { annotationRangeRects } = await load('annotation-geometry');
const { installSelectionDismiss, dismissSelectionOnOutsidePress } = await load('selection-dismiss');

function fakeGeometry(rectProvider) {
  const doc = { defaultView: null };
  const nodeRect = new Map();
  const makeNode = (data, rects) => {
    const node = {
      nodeType: 3, data, length: data.length, isConnected: true,
      ownerDocument: doc, parentElement: null,
    };
    nodeRect.set(node, rects);
    return node;
  };
  let walkerNodes = [];
  doc.createTreeWalker = (root) => {
    let index = -1;
    const walker = {
      set currentNode(value) { index = walkerNodes.indexOf(value); },
      get currentNode() { return walkerNodes[index]; },
      nextNode() { index++; return walkerNodes[index] ?? null; },
    };
    return walker;
  };
  doc.createRange = () => {
    const range = {
      startContainer: null, startOffset: 0, endContainer: null, endOffset: 0,
      setStart(node, offset) { this.startContainer = node; this.startOffset = offset; },
      setEnd(node, offset) { this.endContainer = node; this.endOffset = offset; },
      getClientRects() {
        if (typeof rectProvider === 'function') return rectProvider(this);
        return nodeRect.get(this.startContainer) ?? [];
      },
    };
    return range;
  };
  const select = (nodes, endOffset) => {
    walkerNodes = nodes;
    const root = { nodeType: 1, childNodes: nodes };
    const range = doc.createRange();
    range.startContainer = nodes[0];
    range.startOffset = 0;
    range.endContainer = nodes.at(-1);
    range.endOffset = endOffset ?? nodes.at(-1).length;
    range.commonAncestorContainer = root;
    range.comparePoint = () => 0;
    return range;
  };
  return { doc, makeNode, select };
}

test('selection highlight skips space-only runs and bridges word gaps on the same line', () => {
  const g = fakeGeometry();
  const hello = g.makeNode('Hello', [{ left: 0, right: 30, top: 40, bottom: 60, width: 30, height: 20 }]);
  const space = g.makeNode(' ', [{ left: 30, right: 38, top: 30, bottom: 70, width: 8, height: 40 }]);
  const world = g.makeNode('world', [{ left: 38, right: 78, top: 40, bottom: 60, width: 40, height: 20 }]);
  const trailing = g.makeNode(' ', [{ left: 78, right: 118, top: 40, bottom: 60, width: 40, height: 20 }]);
  const next = g.makeNode('next', [{ left: 0, right: 25, top: 70, bottom: 90, width: 25, height: 20 }]);
  const range = g.select([hello, space, world, trailing, next]);
  const rects = annotationRangeRects(range, true);
  assert.equal(rects.length, 2);
  assert.deepEqual(rects[0], { left: 0, top: 40, right: 78, bottom: 60, width: 78, height: 20 });
  assert.deepEqual(rects[1], { left: 0, top: 70, right: 25, bottom: 90, width: 25, height: 20 });
});

test('selection highlight trims whitespace at range boundaries before measuring', () => {
  const g = fakeGeometry(range => {
    const width = Math.max(0, range.endOffset - range.startOffset) * 10;
    return width > 0
      ? [{ left: range.startOffset * 10, right: range.endOffset * 10, top: 0, bottom: 20, width, height: 20 }]
      : [];
  });
  const node = g.makeNode('  hi  ', []);
  const range = g.select([node], 6);
  const rects = annotationRangeRects(range, true);
  assert.equal(rects.length, 1);
  assert.equal(rects[0].left, 20);
  assert.equal(rects[0].right, 40);
});

function fakeDismissDoc(rects = [{ left: 0, right: 100, top: 0, bottom: 20 }]) {
  const handlers = new Map();
  const timers = new Map();
  let timerId = 0, cleared = 0, selection = null;
  const doc = {
    __anxSuppressClick: false,
    __anxSelectionClearedAt: 0,
    __moduQuickMarkEnabled: false,
    __moduSelectionDragging: false,
    defaultView: {
      setTimeout(fn, ms) { const id = ++timerId; timers.set(id, { fn, ms }); return id; },
      clearTimeout(id) { timers.delete(id); },
    },
    getSelection() { return selection; },
    addEventListener(type, fn) {
      if (!handlers.has(type)) handlers.set(type, []);
      handlers.get(type).push(fn);
    },
    removeEventListener(type, fn) {
      handlers.set(type, (handlers.get(type) ?? []).filter(item => item !== fn));
    },
    press(type, event = {}) {
      const full = { isPrimary: true, button: 0, target: { closest: () => null },
        composedPath: () => [], ...event };
      for (const fn of handlers.get(type) ?? []) fn(full);
    },
  };
  const resetSelection = () => {
    selection = {
      rangeCount: 1, isCollapsed: false,
      getRangeAt: () => ({ getClientRects: () => rects }),
      removeAllRanges() { cleared++; selection.rangeCount = 0; selection.isCollapsed = true; },
    };
  };
  resetSelection();
  return {
    doc, resetSelection, timers,
    cleared: () => cleared,
    expireTimers() { for (const { fn } of [...timers.values()]) fn(); timers.clear(); },
  };
}

test('pressing outside a selection clears it and swallows only the following click', () => {
  const f = fakeDismissDoc();
  const dispose = installSelectionDismiss(f.doc, { now: () => 1234 });
  f.doc.press('pointerdown', { clientX: 10, clientY: 10 });
  assert.equal(f.cleared(), 0, 'press inside selected text keeps the selection');
  f.doc.press('pointerdown', {
    clientX: 300, clientY: 300,
    composedPath: () => [{ hasAttribute: name => name === 'data-modu-selection-handles' }],
  });
  assert.equal(f.cleared(), 0, 'touch-selection handles stay authoritative');
  f.doc.press('pointerdown', { clientX: 300, clientY: 300 });
  assert.equal(f.cleared(), 1);
  assert.equal(f.doc.__anxSuppressClick, true);
  assert.equal(f.doc.__anxSelectionClearedAt, 1234);
  assert.equal([...f.timers.values()][0].ms, 700);
  f.expireTimers();
  assert.equal(f.doc.__anxSuppressClick, false, 'a swipe never swallows a later tap');
  f.resetSelection();
  f.doc.press('touchstart', { clientX: 300, clientY: 300, touches: [{ clientX: 300, clientY: 300 }] });
  assert.equal(f.cleared(), 2);
  dispose();
  f.resetSelection();
  f.doc.press('pointerdown', { clientX: 300, clientY: 300 });
  assert.equal(f.cleared(), 2, 'disposed listener is removed');
});

test('quick mark and active selection drags keep their own dismissal lifecycle', () => {
  const f = fakeDismissDoc();
  f.doc.__moduQuickMarkEnabled = true;
  assert.equal(dismissSelectionOnOutsidePress(f.doc, { x: 300, y: 300 }), true);
  const f2 = fakeDismissDoc();
  const dispose = installSelectionDismiss(f2.doc);
  f2.doc.__moduSelectionDragging = true;
  f2.doc.press('pointerdown', { clientX: 300, clientY: 300 });
  assert.equal(f2.cleared(), 0);
  dispose();
});
