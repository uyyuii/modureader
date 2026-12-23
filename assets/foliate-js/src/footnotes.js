import { sourceBodyFontSize } from './footnote-typography.js'
import { createImageFootnoteBook } from './image-footnotes.js'

const getTypes = el => new Set(el?.getAttributeNS?.('http://www.idpf.org/2007/ops', 'type')?.split(' '))
const getRoles = el => new Set(el?.getAttribute?.('role')?.split(' '))

const isSuper = el => {
    const { verticalAlign } = getComputedStyle(el)
    return verticalAlign === 'super' || /^\d/.test(verticalAlign)
}

const refTypes = ['biblioref', 'glossref', 'noteref']
const refRoles = ['doc-biblioref', 'doc-glossref', 'doc-noteref']
const isFootnoteReference = a => {
    const types = getTypes(a)
    const roles = getRoles(a)
    return {
        yes: refRoles.some(r => roles.has(r)) || refTypes.some(t => types.has(t))
            || a.classList.contains('duokan-footnote'),
        maybe: () => !types.has('backlink') && !roles.has('doc-backlink')
            && (isSuper(a) || a.children.length === 1 && isSuper(a.children[0])
                || isSuper(a.parentElement)),
    }
}

const getReferencedType = el => {
    const types = getTypes(el)
    const roles = getRoles(el)
    return roles.has('doc-biblioentry') || types.has('biblioentry') ? 'biblioentry'
        : roles.has('definition') || types.has('glossdef') ? 'definition'
            : roles.has('doc-endnote') || types.has('endnote') || types.has('rearnote') ? 'endnote'
                : roles.has('doc-footnote') || types.has('footnote')
                    || el?.classList?.contains('duokan-footnote-item') ? 'footnote'
                    : roles.has('note') || types.has('note') ? 'note' : null
}

const isInline = 'a, span, sup, sub, em, strong, i, b, small, big'
const extractFootnote = (doc, anchor) => {
    let el = anchor(doc)
    const target = el
    while (el.matches(isInline)) {
        const parent = el.parentElement
        if (!parent) break
        el = parent
    }
    if (el === doc.body) {
        const sibling = target.nextElementSibling
        if (sibling && !sibling.matches(isInline)) return sibling
        throw new Error('Failed to extract footnote')
    }
    return el
}

export class FootnoteHandler extends EventTarget {
    detectFootnotes = true
    #view
    #request = 0
    close() {
        ++this.#request
        this.#view?.close()
        this.#view?.remove()
        this.#view = null
    }
    #showFragment(book, { index, anchor }, href, sourceFontSize, sourceElement) {
        this.close()
        const request = this.#request
        const view = document.createElement('foliate-view')
        this.#view = view
        const current = () => this.#request === request && this.#view === view
        return new Promise((resolve, reject) => {
            view.addEventListener('load', e => {
                if (!current()) return
                try {
                    const { doc } = e.detail
                    const el = anchor(doc)
                    const type = getReferencedType(el)
                    const hidden = el?.matches?.('aside') && type === 'footnote'
                    if (el) {
                        const range = el.startContainer ? el : doc.createRange()
                        if (!el.startContainer) {
                            if (el.matches('li, aside')) range.selectNodeContents(el)
                            else range.selectNode(el)
                        }
                        const frag = range.extractContents()
                        doc.body.textContent = ''
                        doc.body.appendChild(frag)
                    }
                    const detail = { view, doc, href, type, hidden, target: el, sourceFontSize, sourceElement }
                    this.dispatchEvent(new CustomEvent('render', { detail }))
                    resolve()
                } catch (e) {
                    if (current()) this.close()
                    reject(e)
                }
            })
            view.open(book)
                .then(() => {
                    if (!current()) {
                        view.close()
                        return
                    }
                    this.dispatchEvent(new CustomEvent('before-render', { detail: { view, sourceFontSize } }))
                    return view.goTo(index)
                })
                .then(target => {
                    if (!current()) resolve()
                    else if (!target) throw new Error('Failed to load footnote')
                })
                .catch(error => {
                    if (current()) this.close()
                    reject(error)
                })
        })
    }
    handleImage(e) {
        const { img } = e.detail
        const book = createImageFootnoteBook(img)
        if (!book) return
        e.preventDefault()
        const sourceFontSize = sourceBodyFontSize(img)
        return this.#showFragment(book, {
            index: 0, anchor: doc => doc.querySelector('[role="doc-footnote"]'),
        }, null, sourceFontSize, img)
    }
    async #isFootnoteTarget(book, target) {
        if (!target || typeof target.anchor !== 'function') return false
        const section = book?.sections?.[target.index]
        if (!section?.createDocument) return false
        let doc, el
        try {
            doc = await section.createDocument()
            el = target.anchor(doc)
        } catch (_) {
            return false
        }
        if (!el || el === doc?.body || el === doc?.documentElement) return false
        for (let node = el; node && node !== doc.body; node = node.parentElement) {
            if (getReferencedType(node)) return true
            if (node.localName?.toLowerCase() === 'aside') return true
            const marker = `${node.id ?? ''} ${typeof node.className === 'string' ? node.className : ''}`
            if (/\b(footnotes?|endnotes?|duokan-footnote(?:-item|-content)?|noteref)\b/i.test(marker))
                return true
        }
        return /(?:^|[_\-])(?:fn|note|endnote|footnote|noteref)\d*$/i.test(el.id ?? '')
    }
    handle(book, e) {
        const { a, href } = e.detail
        const { yes, maybe } = isFootnoteReference(a)
        if (yes) {
            e.preventDefault()
            const sourceFontSize = sourceBodyFontSize(a)
            return Promise.resolve(book.resolveHref(href)).then(target =>
                this.#showFragment(book, target, href, sourceFontSize, a))
        }
        else if (this.detectFootnotes && maybe()) {
            e.preventDefault()
            const sourceFontSize = sourceBodyFontSize(a)
            return Promise.resolve(book.resolveHref(href)).then(({ index, anchor }) => {
                const target = { index, anchor: doc => extractFootnote(doc, anchor) }
                return this.#showFragment(book, target, href, sourceFontSize, a)
            })
        }
        // Plain EPUB links (for example <a href="#note1">[1]</a>) have no
        // noteref markup in many non-refined books. Inspect the target chapter
        // and open a popup whenever the anchor really points at a note.
        if (!this.detectFootnotes || !href || !href.includes('#')) return
        e.preventDefault()
        return Promise.resolve(book.resolveHref(href)).then(async target => {
            if (!target || !await this.#isFootnoteTarget(book, target)) return false
            const sourceSize = sourceBodyFontSize(a)
            await this.#showFragment(book, target, href, sourceSize, a)
            return true
        })
    }
}
