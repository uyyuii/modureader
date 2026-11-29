// Preservation of authored (publisher) decorations.
//
// MoRealm encodes publisher CSS into wire markers before its Canvas renderer
// lays out a chapter: coloured boxes, per-side borders, uneven corner radii,
// character-level backgrounds, drop caps and emphasis marks. The Web path has
// no such protocol. foliate-js injects the reader stylesheet *after* the
// book's own CSS, and most of its rules are !important, so those decorations
// silently disappear — the main reason the same EPUB looks plainer here.
//
// This module reads the authored computed styles BEFORE the reader sheet is
// installed and writes them back as a small, high-specificity protection
// sheet. It only adds attributes: text nodes are never split, so CFIs,
// selections, highlights and TTS anchors remain valid.
//
// Deliberately NOT captured: margin, text-indent, text-align, line-height and
// font-family. Those are user-facing typography controls already managed by
// getCSS()/cssOverrides; capturing them would make the settings panel appear
// broken. See useBookStyles and the fine-grained keep* switches for that path.

const RICH_ATTR = 'data-modu-rich'
const DROP_ATTR = 'data-modu-dropcap'
const MAX_ELEMENTS = 3000
const MAX_RULES = 400

const cap = side => side.charAt(0).toUpperCase() + side.slice(1)
const num = value => {
  const n = parseFloat(value)
  return Number.isFinite(n) ? n : null
}
const clean = value => String(value).replace(/[\u0000-\u001f]/g, '')

const transparent = value =>
  !value || value === 'transparent' || value === 'rgba(0, 0, 0, 0)' ||
  value === 'rgba(0,0,0,0)'

// A plain white background is the UA default for most blocks; keeping it
// would paint white rectangles over the reader's dark themes.
const plainBackground = value =>
  transparent(value) || value === 'none' || value === 'rgb(255, 255, 255)'

const CANDIDATE_TAGS = new Set([
  'span', 'div', 'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
  'blockquote', 'table', 'tbody', 'thead', 'tr', 'td', 'th',
  'figure', 'figcaption', 'aside', 'section', 'article',
  'img', 'hr', 'pre', 'code', 'em', 'strong', 'b', 'i', 'u',
  'small', 'cite', 'q', 'sup', 'sub', 'a', 'font',
])

function decorate(el, style, parentStyle, decls) {
  // Character-level colour is the single most visible loss: getCSS() forces
  // every span/heading to the reader colour with !important.
  if (parentStyle && style.color && parentStyle.color &&
      style.color !== parentStyle.color && !transparent(style.color)) {
    decls.push(`color:${clean(style.color)}`)
  }
  if (style.backgroundColor && !plainBackground(style.backgroundColor)) {
    decls.push(`background-color:${clean(style.backgroundColor)}`)
  }
  if (style.backgroundImage && style.backgroundImage !== 'none') {
    decls.push(`background-image:${clean(style.backgroundImage)}`)
  }

  let decorated = decls.length > 0

  for (const side of ['top', 'right', 'bottom', 'left']) {
    const width = num(style[`border${cap(side)}Width`])
    const kind = style[`border${cap(side)}Style`]
    const colour = style[`border${cap(side)}Color`]
    if (width && width > 0 && kind && kind !== 'none' &&
        !transparent(colour)) {
      decls.push(`border-${side}-width:${width}px`)
      decls.push(`border-${side}-style:${kind}`)
      decls.push(`border-${side}-color:${clean(colour)}`)
      decorated = true
    }
  }

  for (const corner of ['top-left', 'top-right', 'bottom-right', 'bottom-left']) {
    const name = corner.split('-').map(cap).join('')
    const radius = num(style[`border${name}Radius`])
    if (radius && radius > 0) {
      decls.push(`border-${corner}-radius:${radius}px`)
      decorated = true
    }
  }

  if (style.float && style.float !== 'none') {
    decls.push(`float:${style.float}`)
    decorated = true
  }

  // Padding matters only together with a box; bare paragraph padding would
  // fight with the reader's margin controls for no visual benefit.
  if (decorated) {
    for (const side of ['top', 'right', 'bottom', 'left']) {
      const padding = num(style[`padding${cap(side)}`])
      if (padding && padding >= 2) decls.push(`padding-${side}:${padding}px`)
    }
  }

  if (style.textEmphasisStyle && style.textEmphasisStyle !== 'none') {
    decls.push(`-webkit-text-emphasis-style:${clean(style.textEmphasisStyle)}`)
    decls.push(`text-emphasis-style:${clean(style.textEmphasisStyle)}`)
    if (style.textEmphasisColor && !transparent(style.textEmphasisColor)) {
      decls.push(`-webkit-text-emphasis-color:${clean(style.textEmphasisColor)}`)
      decls.push(`text-emphasis-color:${clean(style.textEmphasisColor)}`)
    }
  }

  if (style.textDecorationLine && style.textDecorationLine !== 'none' &&
      style.textDecorationLine !== 'underline') {
    decls.push(`text-decoration-line:${clean(style.textDecorationLine)}`)
  }

  // Inline emphasis: a span whose size differs sharply from its parent is
  // almost always an intentional typographic accent (MoRealm SIZE_START).
  const size = num(style.fontSize)
  const parentSize = parentStyle ? num(parentStyle.fontSize) : null
  if (size && parentSize && Math.abs(size - parentSize) > parentSize * 0.25) {
    decls.push(`font-size:${size}px`)
  }
  if (style.fontStyle && style.fontStyle !== 'normal' &&
      style.fontStyle !== parentStyle?.fontStyle) {
    decls.push(`font-style:${style.fontStyle}`)
  }
}

/**
 * Capture authored decorations from a freshly loaded chapter document.
 * Must be called before foliate-js installs its reader stylesheet.
 * @returns {{css: string, count: number}}
 */
export function captureRichTypography(doc) {
  if (!doc?.body || typeof doc.defaultView?.getComputedStyle !== 'function') {
    return { css: '', count: 0 }
  }
  const view = doc.defaultView
  const elements = doc.body.querySelectorAll('*')
  const rules = []
  let seen = 0

  for (const el of elements) {
    if (seen >= MAX_ELEMENTS || rules.length >= MAX_RULES) break
    if (!CANDIDATE_TAGS.has(el.localName)) continue
    seen++

    let style, parentStyle
    try {
      style = view.getComputedStyle(el)
      parentStyle = el.parentElement
        ? view.getComputedStyle(el.parentElement) : null
    } catch (_) {
      continue
    }

    const decls = []
    decorate(el, style, parentStyle, decls)
    if (decls.length) {
      const id = rules.length + 1
      el.setAttribute(RICH_ATTR, String(id))
      // html body + attribute selector outranks the reader's
      // "body :is(h1…span…)" rule at equal !important specificity.
      // !important must decorate EVERY declaration, not just the last one.
      const important = decls.map(decl => `${decl}!important`).join(';')
      rules.push(`html body [${RICH_ATTR}="${id}"]{${important}}`)
    }

    // Drop cap (MoRealm's first-letter emphasis). ::first-letter computed
    // values are best-effort: some engines report the base size.
    if (rules.length < MAX_RULES && /^(p|div)$/i.test(el.localName)) {
      try {
        const first = view.getComputedStyle(el, '::first-letter')
        const base = num(style.fontSize)
        const drop = num(first.fontSize)
        if (base && drop && drop > base * 1.5) {
          el.setAttribute(DROP_ATTR, '1')
          rules.push(
            `html body [${DROP_ATTR}="1"]::first-letter{` +
            `font-size:${drop}px!important;line-height:1!important;` +
            `float:left!important;margin-right:0.08em!important}`)
        }
      } catch (_) { /* ::first-letter unsupported */ }
    }
  }

  return { css: rules.join('\n'), count: rules.length }
}

/**
 * Install (or refresh) the protection sheet as an independent <style> so
 * paginator.setStyles() — which owns only its own before/after pair — never
 * overwrites it. Appended last so equal-specificity rules win.
 */
export function installRichTypography(doc, enabled = true) {
  if (!doc?.head) return null
  const { css, count } = captureRichTypography(doc)
  if (!css) return null
  let style = doc.querySelector('style.modu-rich-style')
  if (!style) {
    style = doc.createElement('style')
    style.className = 'modu-rich-style'
    doc.head.appendChild(style)
  }
  style.textContent = css
  style.disabled = !enabled
  return { style, count }
}

export function setRichTypographyEnabled(doc, enabled) {
  const style = doc?.querySelector?.('style.modu-rich-style')
  if (style) style.disabled = !enabled
  return !!style
}
