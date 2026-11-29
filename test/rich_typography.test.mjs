// Actions build trigger for v1.3.10+10177.
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  captureRichTypography,
  installRichTypography,
  setRichTypographyEnabled,
} from '../assets/foliate-js/src/rich-typography.js';

const baseStyle = () => ({
  color: 'rgb(0, 0, 0)',
  backgroundColor: 'rgba(0, 0, 0, 0)',
  backgroundImage: 'none',
  borderTopWidth: '0px', borderTopStyle: 'none', borderTopColor: 'rgb(0, 0, 0)',
  borderRightWidth: '0px', borderRightStyle: 'none', borderRightColor: 'rgb(0, 0, 0)',
  borderBottomWidth: '0px', borderBottomStyle: 'none', borderBottomColor: 'rgb(0, 0, 0)',
  borderLeftWidth: '0px', borderLeftStyle: 'none', borderLeftColor: 'rgb(0, 0, 0)',
  borderTopLeftRadius: '0px', borderTopRightRadius: '0px',
  borderBottomRightRadius: '0px', borderBottomLeftRadius: '0px',
  paddingTop: '0px', paddingRight: '0px', paddingBottom: '0px', paddingLeft: '0px',
  float: 'none', textEmphasisStyle: 'none', textDecorationLine: 'none',
  fontSize: '16px', fontStyle: 'normal',
});

function fixture() {
  const body = {
    localName: 'body',
    attrs: {},
    childNodes: [{ text: '天地玄黄' }],
    setAttribute(key, value) { this.attrs[key] = value; },
  };
  const span = {
    localName: 'span',
    attrs: {},
    parentElement: body,
    setAttribute(key, value) { this.attrs[key] = value; },
  };
  const para = {
    localName: 'p',
    attrs: {},
    parentElement: body,
    setAttribute(key, value) { this.attrs[key] = value; },
  };
  body.querySelectorAll = () => [span, para];

  const spanStyle = {
    ...baseStyle(),
    color: 'rgb(200, 0, 0)',
    backgroundColor: 'rgb(255, 220, 180)',
    borderBottomWidth: '2px',
    borderBottomStyle: 'solid',
    borderBottomColor: 'rgb(120, 60, 20)',
    borderTopLeftRadius: '8px',
    fontSize: '24px',
  };
  const computed = new WeakMap([[span, spanStyle], [para, baseStyle()]]);

  const head = {
    children: [],
    appendChild(child) { this.children.push(child); return child; },
    querySelector(selector) {
      return this.children.find(child => child.className === 'modu-rich-style') ?? null;
    },
  };
  const doc = {
    body,
    head,
    defaultView: {
      getComputedStyle: (el, pseudo) =>
        pseudo ? { ...baseStyle(), fontSize: '16px' } : (computed.get(el) ?? baseStyle()),
    },
    createElement: () => ({ className: '', textContent: '', disabled: false }),
    querySelector: selector => head.querySelector(selector),
  };
  return { doc, body, span, para, head };
}

test('captures authored colour and box decoration with !important on every declaration', () => {
  const { doc, span } = fixture();
  const { css, count } = captureRichTypography(doc);
  assert.ok(count >= 1);
  assert.match(css, /html body \[data-modu-rich="1"\]/);
  assert.match(css, /color:rgb\(200, 0, 0\)!important/);
  assert.match(css, /background-color:rgb\(255, 220, 180\)!important/);
  assert.match(css, /border-bottom-width:2px!important/);
  assert.match(css, /border-bottom-style:solid!important/);
  assert.match(css, /border-top-left-radius:8px!important/);
  // Every declaration must carry its own !important, not just the last one.
  for (const decl of css.split('\n').flatMap(rule =>
      rule.slice(rule.indexOf('{') + 1, -1).split(';').filter(Boolean))) {
    assert.match(decl, /!important$/, `declaration without !important: ${decl}`);
  }
  assert.equal(span.attrs['data-modu-rich'], '1');
});

test('leaves user typography controls to the settings panel', () => {
  const { doc } = fixture();
  const { css } = captureRichTypography(doc);
  assert.doesNotMatch(css, /margin-block/);
  assert.doesNotMatch(css, /text-indent/);
  assert.doesNotMatch(css, /text-align/);
  assert.doesNotMatch(css, /line-height/);
});

test('never splits or rewrites text nodes', () => {
  const { doc, body } = fixture();
  const before = JSON.stringify(body.childNodes);
  captureRichTypography(doc);
  assert.equal(JSON.stringify(body.childNodes), before);
  assert.equal(body.childNodes.length, 1);
});

test('installs one independent sheet and toggles it without rebuilding chapters', () => {
  const { doc, head } = fixture();
  const first = installRichTypography(doc, true);
  assert.ok(first);
  assert.equal(first.style.className, 'modu-rich-style');
  assert.equal(first.style.disabled, false);
  assert.equal(head.children.length, 1);

  assert.equal(setRichTypographyEnabled(doc, false), true);
  assert.equal(first.style.disabled, true);

  const second = installRichTypography(doc, false);
  assert.equal(second.style, first.style);
  assert.equal(head.children.length, 1, 're-install must reuse the same sheet');
});
