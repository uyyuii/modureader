// Mobile WebViews keep a script-created selection alive after the reader taps
// elsewhere, so the highlight and Flutter toolbar can stay stuck on screen.
// A fresh press outside the selected glyphs dismisses it like a native reader.
const SLOP = 6;

const activeSelection = doc => {
  const selection = doc.getSelection?.();
  return selection?.rangeCount && !selection.isCollapsed ? selection : null;
};

const rectContains = (rect, x, y) =>
  x >= rect.left - SLOP && x <= rect.right + SLOP &&
  y >= rect.top - SLOP && y <= rect.bottom + SLOP;

export const pointInsideRange = (range, x, y) => {
  const rects = range.getClientRects?.();
  if (rects?.length)
    return [...rects].some(rect => rectContains(rect, x, y));
  const rect = range.getBoundingClientRect?.();
  return !!rect && rectContains(rect, x, y);
};

export function dismissSelectionOnOutsidePress(doc, point, { now = Date.now } = {}) {
  const selection = activeSelection(doc);
  if (!selection) return false;
  const range = selection.getRangeAt(0);
  if (pointInsideRange(range, point.x, point.y)) return false;
  const win = doc.defaultView;
  const setTimer = win?.setTimeout?.bind(win) ?? setTimeout;
  const clearTimer = win?.clearTimeout?.bind(win) ?? clearTimeout;
  doc.__anxSelectionClearedAt = now();
  doc.__anxSuppressClick = true;
  // A swipe that clears the selection never produces a click; expire the
  // guard so it cannot swallow a later deliberate tap.
  clearTimer(doc.__anxSuppressClickTimer);
  doc.__anxSuppressClickTimer = setTimer(() => { doc.__anxSuppressClick = false; }, 700);
  selection.removeAllRanges();
  return true;
}

export function installSelectionDismiss(doc, { now = Date.now } = {}) {
  const onHandle = event => {
    if (event.composedPath?.().some?.(node => node?.hasAttribute?.('data-modu-selection-handles'))) return true;
    return !!event.target?.closest?.('[data-modu-selection-handles]');
  };
  const onPress = event => {
    if (doc.__moduQuickMarkEnabled || doc.__moduSelectionDragging) return;
    if (event.isPrimary === false || event.button > 0) return;
    if (onHandle(event)) return;
    const point = event.touches?.[0] ?? event;
    if (!Number.isFinite(point?.clientX) || !Number.isFinite(point?.clientY)) return;
    dismissSelectionOnOutsidePress(doc, { x: point.clientX, y: point.clientY }, { now });
  };
  const types = ['pointerdown', 'touchstart'];
  for (const type of types) doc.addEventListener(type, onPress, { capture: true });
  return () => {
    for (const type of types) doc.removeEventListener(type, onPress, true);
    const win = doc.defaultView;
    (win?.clearTimeout?.bind(win) ?? clearTimeout)(doc.__anxSuppressClickTimer);
    doc.__anxSuppressClickTimer = undefined;
  };
}
