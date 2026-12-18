// Text replacement ("text purification"): replaces matched text inside the
// rendered chapter while leaving the book file untouched. Unlike text filters
// (which hide matches with spans), replacements rewrite the data of existing
// text nodes, so node counts stay stable and CFIs keep resolving.
const states = new WeakMap()
const SKIP = 'script,style,textarea,svg,math,rt,rp,noscript,template'
const BLOCKS = 'p,li,blockquote,pre,td,th,h1,h2,h3,h4,h5,h6,div,section,article'
const MAX_RULES = 200
const MAX_MATCHES = 20000

function expandReplacement(template, match, input) {
  let out = ''
  const index = typeof match.index === 'number' ? match.index : 0
  const matched = match[0] ?? ''
  for (let i = 0; i < template.length; i++) {
    const ch = template[i]
    if (ch !== '$' || i === template.length - 1) { out += ch; continue }
    const next = template[i + 1]
    if (next === '$') { out += '$'; i++ }
    else if (next === '&') { out += matched; i++ }
    else if (next === '`') { out += input.slice(0, index); i++ }
    else if (next === "'") { out += input.slice(index + matched.length); i++ }
    else if (next >= '0' && next <= '9') {
      let digits = next
      if (i + 2 < template.length && template[i + 2] >= '0' && template[i + 2] <= '9') {
        const two = template.slice(i + 1, i + 3)
        if (Number(two) > 0 && Number(two) < match.length) digits = two
      }
      const group = Number(digits)
      if (group > 0 && group < match.length) {
        out += match[group] ?? ''
      } else {
        out += '$' + digits
      }
      i += digits.length
    } else { out += ch }
  }
  return out
}

// Replace one [start, end) range of the concatenated segments with [text].
function replaceRange(segments, start, end, text) {
  let ownerIndex = null
  let pos = 0
  for (const seg of segments) {
    if (start >= pos && start < pos + seg.text.length) { ownerIndex = seg.nodeIndex; break }
    pos += seg.text.length
  }
  if (ownerIndex == null) {
    ownerIndex = segments.length ? segments[segments.length - 1].nodeIndex : 0
  }
  const out = []
  let inserted = false
  const insert = () => {
    if (inserted) return
    inserted = true
    if (text) out.push({ nodeIndex: ownerIndex, text })
  }
  pos = 0
  for (const seg of segments) {
    const len = seg.text.length
    const segStart = pos
    const segEnd = pos + len
    pos = segEnd
    if (segEnd <= start || segStart >= end) {
      if (segStart >= end) insert()
      out.push(seg)
      continue
    }
    const localStart = Math.max(start, segStart) - segStart
    const localEnd = Math.min(end, segEnd) - segStart
    if (localStart > 0) out.push({ nodeIndex: seg.nodeIndex, text: seg.text.slice(0, localStart) })
    if (!inserted && start >= segStart && start < segEnd) insert()
    const rest = seg.text.slice(localEnd)
    if (rest) out.push({ nodeIndex: seg.nodeIndex, text: rest })
  }
  insert()
  const merged = []
  for (const seg of out) {
    const last = merged[merged.length - 1]
    if (last && last.nodeIndex === seg.nodeIndex) last.text += seg.text
    else merged.push({ nodeIndex: seg.nodeIndex, text: seg.text })
  }
  return merged
}

function buildRules(rules) {
  if (!Array.isArray(rules)) return []
  const list = []
  for (const rule of rules.slice(0, MAX_RULES)) {
    const pattern = typeof rule?.pattern === 'string' ? rule.pattern.slice(0, 512) : ''
    if (!pattern) continue
    const replacement = typeof rule?.replacement === 'string' ? rule.replacement.slice(0, 1024) : ''
    const regex = rule.regex === true || rule.regex === 'true'
    const ignoreCase = rule.ignoreCase === true || rule.ignoreCase === 'true'
    let expression = null
    if (regex) {
      try { expression = new RegExp(pattern, ignoreCase ? 'gi' : 'g') } catch { continue }
    }
    list.push({ pattern, replacement, regex, ignoreCase, expression })
  }
  return list
}

function findMatches(rule, text) {
  const matches = []
  if (rule.regex) {
    const expression = rule.expression
    expression.lastIndex = 0
    let match
    while ((match = expression.exec(text)) !== null) {
      // Zero-length matches would replace at every position and explode layout.
      if (!match[0].length) {
        if (expression.lastIndex <= match.index) expression.lastIndex = match.index + 1
        if (expression.lastIndex > text.length) break
        continue
      }
      matches.push({
        start: match.index,
        end: match.index + match[0].length,
        text: expandReplacement(rule.replacement, match, text),
      })
      if (matches.length >= MAX_MATCHES) break
    }
    return matches
  }
  const needle = rule.pattern
  let hay = text
  let pat = needle
  if (rule.ignoreCase) {
    const lowerText = text.toLowerCase()
    const lowerNeedle = needle.toLowerCase()
    // Case mapping can change string length (e.g. İ); fall back to exact match.
    if (lowerText.length === text.length && lowerNeedle.length === needle.length) {
      hay = lowerText
      pat = lowerNeedle
    }
  }
  let from = 0
  while (from <= hay.length - pat.length) {
    const index = hay.indexOf(pat, from)
    if (index < 0) break
    const matched = text.slice(index, index + needle.length)
    const pseudo = Object.assign([matched], { index })
    matches.push({
      start: index,
      end: index + needle.length,
      text: expandReplacement(rule.replacement, pseudo, text),
    })
    from = index + Math.max(1, needle.length)
    if (matches.length >= MAX_MATCHES) break
  }
  return matches
}

function transformGroup(nodes, rules) {
  let segments = nodes.map((node, i) => ({ nodeIndex: i, text: node.data }))
  let changed = false
  for (const rule of rules) {
    const text = segments.map(seg => seg.text).join('')
    if (!text) break
    const matches = findMatches(rule, text)
    if (!matches.length) continue
    // Apply right to left so earlier offsets stay valid while lengths change.
    for (let i = matches.length - 1; i >= 0; i--) {
      const m = matches[i]
      segments = replaceRange(segments, m.start, m.end, m.text)
    }
    changed = true
  }
  if (!changed) return false
  let applied = false
  for (let i = 0; i < nodes.length; i++) {
    let next = ''
    for (const seg of segments) if (seg.nodeIndex === i) next += seg.text
    if (nodes[i].data !== next) {
      nodes[i].data = next
      applied = true
    }
  }
  return applied
}

/// Applies [rules] to the chapter document, restoring previously replaced text
/// first. Returns true when visible text changed or was restored.
export function applyTextReplacements(doc, rules = []) {
  if (!doc) return false
  const signature = JSON.stringify(rules ?? [])
  const previous = states.get(doc)
  if (previous?.signature === signature) return false
  let restored = false
  if (previous) {
    for (const [node, original] of previous.nodes) {
      if (node.data !== original) { node.data = original; restored = true }
    }
  }
  const list = buildRules(rules)
  const state = { signature, nodes: new Map() }
  states.set(doc, state)
  if (!list.length || !doc?.body) return restored || !!previous?.nodes.size
  const groups = new Map()
  const walker = doc.createTreeWalker(doc.body, 4)
  let node
  while ((node = walker.nextNode())) {
    if (!node.data || !node.parentElement) continue
    if (node.parentElement.closest(SKIP)) continue
    const owner = node.parentElement.closest(BLOCKS) ?? doc.body
    let group = groups.get(owner)
    if (!group) { group = []; groups.set(owner, group) }
    group.push(node)
  }
  let changed = false
  for (const nodes of groups.values()) {
    if (!nodes.length) continue
    const snapshot = nodes.map(n => n.data)
    if (!transformGroup(nodes, list)) continue
    changed = true
    for (let i = 0; i < nodes.length; i++) {
      const current = nodes[i].data
      if (current !== snapshot[i]) {
        state.nodes.set(nodes[i], snapshot[i])
      }
    }
  }
  return restored || changed
}

/// Drops the recorded state after the caller restored the document content
/// itself (e.g. book.js reading-features reset).
export function clearTextReplacements(doc) {
  states.delete(doc)
}
