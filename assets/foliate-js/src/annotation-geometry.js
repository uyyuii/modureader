// Chapter Range rects are relative to the iframe viewport. Annotation SVGs
// live in the parent document. Convert through their actual transforms rather
// than assuming both origins coincide (preloaded chapters have their own padding).
export const annotationPointMapper = (doc, svg) => {
    const frame = doc.defaultView?.frameElement
    const matrix = svg.getScreenCTM?.()
    if (!frame || !matrix) return ({ x, y }) => ({ x, y })
    const inverse = matrix.inverse()
    if (![inverse.a, inverse.b, inverse.c, inverse.d, inverse.e, inverse.f].every(Number.isFinite))
        return ({ x, y }) => ({ x, y }) // Hidden/collapsed cached frame; redraw on activation.
    if (svg.ownerDocument === doc) return ({ x, y }) => ({
        x: inverse.a * x + inverse.c * y + inverse.e,
        y: inverse.b * x + inverse.d * y + inverse.f,
    })
    const bounds = frame.getBoundingClientRect()
    const scaleX = frame.offsetWidth ? bounds.width / frame.offsetWidth : 1
    const scaleY = frame.offsetHeight ? bounds.height / frame.offsetHeight : 1
    return ({ x, y }) => {
        const screenX = bounds.left + (frame.clientLeft + x) * scaleX
        const screenY = bounds.top + (frame.clientTop + y) * scaleY
        return { x: inverse.a * screenX + inverse.c * screenY + inverse.e,
            y: inverse.b * screenX + inverse.d * screenY + inverse.f }
    }
}

export const annotationRect = (rect, map, zoom = 1) => {
    const a = map({ x: rect.left * zoom, y: rect.top * zoom })
    const b = map({ x: rect.right * zoom, y: rect.bottom * zoom })
    const left = Math.min(a.x, b.x), top = Math.min(a.y, b.y)
    const right = Math.max(a.x, b.x), bottom = Math.max(a.y, b.y)
    return { left, top, right, bottom, width: right - left, height: bottom - top }
}

// Inline page runs and their text return duplicate native rects. Paint text
// fragments only, merging neighbours so highlights/underlines stay continuous.
export const annotationRangeRects = (range, textOnly = false) => {
    const doc = range.startContainer?.ownerDocument
    if (!textOnly && !doc?.querySelector('modu-page-run')?.__moduPageRun)
        return Array.from(range.getClientRects())
    const root = range.commonAncestorContainer
    const walker = doc.createTreeWalker(root, 4 | 8)
    const rects = []
    const isText = node => node.nodeType === 3 || node.nodeType === 4
    let first = range.startContainer
    if (!isText(first)) {
        if (range.startOffset < first.childNodes.length) first = first.childNodes[range.startOffset]
        else {
            while (first !== root && !first.nextSibling) first = first.parentNode
            if (first === root) return []
            first = first.nextSibling
        }
    }
    walker.currentNode = first
    const part = doc.createRange()
    for (let node = isText(first) ? first : walker.nextNode(); node; node = walker.nextNode()) {
        if (range.comparePoint(node, 0) > 0) break
        let start = node === range.startContainer ? range.startOffset : 0
        let end = node === range.endContainer ? range.endOffset : node.length
        // Space-only runs (and selection boundary whitespace) have no ink to
        // highlight; their boxes can stretch to the line end on justified
        // Latin text or sit on a different baseline than neighbouring glyphs.
        const data = node.data ?? ''
        while (start < end && /\s/u.test(data[start])) start++
        while (end > start && /\s/u.test(data[end - 1])) end--
        if (start < end) {
            part.setStart(node, start)
            part.setEnd(node, end)
            for (const r of part.getClientRects())
                if (r.width > 0 && r.height > 0) rects.push(annotationRect(r, p => p))
        }
        if (node === range.endContainer) break
    }
    if (rects.length < 2) return rects
    const style = doc.defaultView?.getComputedStyle?.(
        range.startContainer.nodeType === 1 ? range.startContainer : range.startContainer.parentElement)
    const vertical = /^(vertical|sideways)/.test(style?.writingMode ?? '')
    const sorted = rects.sort((a, b) => vertical ? a.left - b.left || a.top - b.top
        : a.top - b.top || a.left - b.left)
    const sameLine = (a, b) => {
        if (vertical) {
            const width = Math.max(a.right - a.left, b.right - b.left)
            const center = Math.abs((a.left + a.right) / 2 - (b.left + b.right) / 2)
            const gap = b.top - a.bottom
            return center <= Math.max(2, width * 0.4) && gap >= -1 && gap <= Math.max(6, width * 0.75)
        }
        const height = Math.max(a.bottom - a.top, b.bottom - b.top)
        const center = Math.abs((a.top + a.bottom) / 2 - (b.top + b.bottom) / 2)
        const gap = b.left - a.right
        return center <= Math.max(2, height * 0.4) && gap >= -1 && gap <= Math.max(6, height * 0.75)
    }
    const merged = []
    for (const r of sorted) {
        const last = merged.at(-1)
        if (last && sameLine(last, r)) {
            last.left = Math.min(last.left, r.left)
            last.top = Math.min(last.top, r.top)
            last.right = Math.max(last.right, r.right)
            last.bottom = Math.max(last.bottom, r.bottom)
            last.width = last.right - last.left
            last.height = last.bottom - last.top
        } else merged.push(r)
    }
    return merged
}
