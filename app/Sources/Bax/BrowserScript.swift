enum BrowserScript {
    static let page = #"""
    (() => {
      const post = (kind, text) => {
        try { window.webkit.messageHandlers.baxPage.postMessage({ kind, text: String(text).slice(0, 500) }) } catch {}
      }
      const show = value => {
        if (value instanceof Error) return value.stack ? `${value.name}: ${value.message}` : String(value)
        if (typeof value === 'object' && value !== null) { try { return JSON.stringify(value) } catch { return String(value) } }
        return String(value)
      }
      for (const kind of ['error', 'warn']) {
        const own = console[kind]
        console[kind] = function (...args) {
          post(kind, args.map(show).join(' '))
          return own.apply(this, args)
        }
      }
      addEventListener('error', event => {
        if (event.target && event.target !== window) {
          const source = event.target.src || event.target.href
          if (source) post('error', `could not load ${source}`)
        } else {
          post('error', `${event.message} (${event.filename}:${event.lineno})`)
        }
      }, true)
      addEventListener('unhandledrejection', event => post('error', `unhandled rejection: ${show(event.reason)}`))
      const load = window.fetch
      if (load) {
        window.fetch = async function (...args) {
          post('begin', '')
          try {
            const response = await load.apply(this, args)
            if (response.status >= 400) post('error', `${response.status} from ${response.url}`)
            return response
          } catch (error) {
            const target = args[0] && args[0].url ? args[0].url : args[0]
            if (!error || error.name !== 'AbortError') post('error', `request to ${target} failed: ${show(error)}`)
            throw error
          } finally {
            post('end', '')
          }
        }
      }
      const send = XMLHttpRequest.prototype.send
      XMLHttpRequest.prototype.send = function (...args) {
        post('begin', '')
        this.addEventListener('loadend', () => {
          post('end', '')
          if (this.status >= 400) post('error', `${this.status} from ${this.responseURL}`)
        }, { once: true })
        return send.apply(this, args)
      }
    })()
    """#

    static let tools = #"""
    (() => {
      if (globalThis.bax) return
      const numbers = new WeakMap()
      const elements = new Map()
      let next = 1
      let touched = performance.now()
      const watched = new WeakSet()
      const watch = root => {
        if (watched.has(root)) return
        watched.add(root)
        new MutationObserver(() => { touched = performance.now() })
          .observe(root, { subtree: true, childList: true, characterData: true, attributes: true })
      }
      watch(document)

      const ROLES = new Set(['button', 'link', 'checkbox', 'radio', 'switch', 'tab', 'menuitem', 'menuitemcheckbox',
        'menuitemradio', 'option', 'combobox', 'textbox', 'searchbox', 'slider', 'spinbutton', 'treeitem'])
      const SKIP = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'HEAD', 'META', 'LINK', 'OPTION', 'DATALIST'])
      const USABLE = 'a[href],button,input,select,textarea,summary,[contenteditable=""],[contenteditable="true"],[role=button],[role=link],[role=checkbox],[role=tab],[role=menuitem],[role=switch]'
      const clean = text => (text || '').replace(/\s+/g, ' ').trim()
      const clip = (text, size) => text.length > size ? text.slice(0, size - 1) + '…' : text
      const quote = text => JSON.stringify(clip(clean(text), 120))
      const styleOf = el => el.ownerDocument.defaultView.getComputedStyle(el)
      const parentOf = node => node.assignedSlot || node.parentElement || (node.getRootNode() instanceof ShadowRoot ? node.getRootNode().host : null)

      const number = el => {
        let id = numbers.get(el)
        if (!id) {
          id = next++
          numbers.set(el, id)
          elements.set(id, new WeakRef(el))
        }
        return id
      }

      const visible = (el, style) => {
        if (style.display === 'contents') return true
        if (style.display === 'none') return false
        if (style.visibility !== 'visible' && !el.children.length) return false
        return true
      }

      const kindOf = (el, style) => {
        const role = (el.getAttribute('role') || '').split(' ')[0]
        if (ROLES.has(role)) return role
        switch (el.tagName) {
          case 'A': return el.hasAttribute('href') ? 'link' : null
          case 'BUTTON': case 'SUMMARY': return 'button'
          case 'SELECT': return 'select'
          case 'LABEL':
            return el.control && ['checkbox', 'radio', 'file'].includes(el.control.type) && !el.control.getClientRects().length ? el.control.type : null
          case 'TEXTAREA': return 'textbox'
          case 'INPUT':
            switch (el.type) {
              case 'hidden': return null
              case 'checkbox': case 'radio': return el.type
              case 'button': case 'submit': case 'reset': case 'image': return 'button'
              case 'range': return 'slider'
              case 'file': return 'file'
              case 'text': return 'textbox'
              default: return `${el.type} field`
            }
        }
        if (el.isContentEditable && !(parentOf(el) && parentOf(el).isContentEditable)) return 'editor'
        if (style.cursor === 'pointer' && el.tagName !== 'LABEL') {
          const parent = parentOf(el)
          if (!parent || (styleOf(parent).cursor !== 'pointer' && !el.querySelector(USABLE))) return 'clickable'
        }
        return null
      }

      const labelText = node => {
        if (node.nodeType === 3) return node.data
        if (node.nodeType !== 1 || ['SELECT', 'TEXTAREA', 'STYLE', 'SCRIPT'].includes(node.tagName)) return ' '
        return [...node.childNodes].map(labelText).join('')
      }

      const nameOf = el => {
        const root = el.getRootNode()
        const by = el.getAttribute('aria-labelledby')
        if (by) {
          const text = clean(by.split(/\s+/).map(id => root.getElementById ? root.getElementById(id)?.textContent : '').join(' '))
          if (text) return text
        }
        const label = clean(el.getAttribute('aria-label'))
        if (label) return label
        if (el.labels && el.labels.length) {
          const text = clean([...el.labels].map(labelText).join(' '))
          if (text) return text
        }
        if (el.tagName === 'INPUT' && ['button', 'submit', 'reset', 'image'].includes(el.type)) {
          return clean(el.value) || clean(el.alt) || (el.type === 'submit' ? 'Submit' : '')
        }
        if (!['INPUT', 'SELECT', 'TEXTAREA'].includes(el.tagName) && !el.isContentEditable) {
          const text = clean(el.innerText)
          if (text) return text
          const picture = el.querySelector('img[alt],svg title,[aria-label],[title]')
          if (picture) {
            const own = clean(picture.getAttribute('alt') || picture.getAttribute('aria-label') || picture.getAttribute('title') || picture.textContent)
            if (own) return own
          }
        }
        return clean(el.getAttribute('placeholder')) || clean(el.getAttribute('title')) || clean(el.getAttribute('name')) || clean(el.getAttribute('data-testid'))
      }

      const address = href => {
        try {
          const url = new URL(href, location.href)
          if (url.hash && url.href.split('#')[0] === location.href.split('#')[0]) return clip(url.hash, 110)
          const folder = location.pathname.replace(/[^/]*$/, '')
          if (url.protocol === 'file:' && url.pathname.startsWith(folder)) return clip(decodeURI(url.pathname.slice(folder.length)), 110)
          const text = url.origin === location.origin && url.origin !== 'null' ? url.pathname + url.search + url.hash : url.href
          return clip(text, 110)
        } catch { return clip(href, 110) }
      }

      const describe = (el, kind, named) => {
        const parts = [`${number(el)} ${kind}`]
        if (named) {
          const name = nameOf(el)
          if (name) parts.push(quote(name))
        }
        if (el.tagName === 'A' && el.hasAttribute('href')) {
          const href = el.getAttribute('href')
          if (href && !href.startsWith('javascript:')) parts.push('→ ' + address(href))
        }
        if (el.tagName === 'SELECT') {
          const options = [...el.options].map(o => clean(o.label))
          parts.push('= ' + quote([...el.selectedOptions].map(o => o.label).join(', ')))
          parts.push('options: ' + options.slice(0, 15).map(o => clip(o, 40)).join(' | ') + (options.length > 15 ? ` (+${options.length - 15})` : ''))
        } else if (['INPUT', 'TEXTAREA'].includes(el.tagName) && !['checkbox', 'radio', 'button', 'submit', 'reset', 'image'].includes(el.type)) {
          if (el.type === 'password') { if (el.value) parts.push('(filled)') }
          else if (el.type === 'file') { if (el.files.length) parts.push(`(${el.files.length} chosen)`) }
          else if (el.value) parts.push('= ' + quote(el.value))
        } else if (kind === 'editor' && clean(el.innerText)) {
          parts.push('= ' + quote(el.innerText))
        }
        if (el.checked === true || el.tagName === 'LABEL' && el.control && el.control.checked || el.getAttribute('aria-checked') === 'true') parts.push('checked')
        if (el.getAttribute('aria-selected') === 'true') parts.push('selected')
        if (el.getAttribute('aria-pressed') === 'true') parts.push('pressed')
        const current = el.getAttribute('aria-current')
        if (current && current !== 'false') parts.push('current')
        const open = el.getAttribute('aria-expanded')
        if (open) parts.push(open === 'true' ? 'expanded' : 'collapsed')
        if (el.disabled || el.getAttribute('aria-disabled') === 'true') parts.push('disabled')
        if (el.required || el.getAttribute('aria-required') === 'true') parts.push('required')
        if (el.getAttribute('aria-invalid') === 'true') parts.push('invalid')
        return `[${parts.join(' ')}]`
      }

      const reader = () => {
        const lines = []
        let line = ''
        return {
          lines,
          add(text) {
            const value = text.replace(/\s+/g, ' ')
            if (!value.trim()) { if (line && !line.endsWith(' ')) line += ' '; return }
            line += value
          },
          mark(text) { line += (line && !line.endsWith(' ') ? ' ' : '') + text + ' ' },
          flush() { const text = line.replace(/ {2,}/g, ' ').trim(); if (text) lines.push(text); line = '' },
        }
      }

      let budget = 0
      const children = (el, out) => {
        const root = el.shadowRoot
        if (root) watch(root)
        const nodes = root ? root.childNodes : el.tagName === 'SLOT' && el.assignedNodes().length ? el.assignedNodes() : el.childNodes
        for (const node of nodes) walk(node, out)
      }
      const inside = (el, prefix, out) => {
        out.flush()
        const own = reader()
        children(el, own)
        own.flush()
        own.lines.forEach((text, index) => out.lines.push(index ? text : prefix + text))
      }

      const walk = (node, out) => {
        if (budget-- <= 0) return
        if (node.nodeType === 3) {
          const parent = parentOf(node) || node.parentElement
          if (node.data.trim() && parent && styleOf(parent).visibility !== 'visible') return
          return out.add(node.data)
        }
        if (node.nodeType !== 1 || SKIP.has(node.tagName)) return
        const el = node
        const style = styleOf(el)
        if (!visible(el, style) || el.getAttribute('aria-hidden') === 'true' && !el.querySelector(USABLE)) return
        const tag = el.tagName
        if (tag === 'LABEL' && !kindOf(el, style) && el.control && el.control.getClientRects().length && !el.querySelector('a[href],button')) {
          if (!style.display.startsWith('inline')) out.flush()
          if (el.contains(el.control)) walk(el.control, out)
          return
        }
        if (tag === 'BR') return out.flush()
        if (tag === 'HR') return out.flush()
        const kind = kindOf(el, style)
        const block = !style.display.startsWith('inline') && style.display !== 'contents'
        if (kind) {
          if (style.visibility !== 'visible') return
          const field = ['INPUT', 'SELECT', 'TEXTAREA'].includes(tag) || kind === 'editor'
          const rich = !field && (el.querySelector(USABLE + ',h1,h2,h3,h4,li,p') || clean(el.innerText).length > 110)
          if (block && !['button', 'link', 'tab', 'checkbox', 'radio', 'switch'].includes(kind)) out.flush()
          out.mark(describe(el, kind, !rich))
          if (rich) children(el, out)
          if (block && (rich || kind === 'clickable')) out.flush()
          return
        }
        if (/^H[1-6]$/.test(tag)) return inside(el, '#'.repeat(+tag[1]) + ' ', out)
        if (tag === 'LI') return inside(el, '- ', out)
        if (tag === 'TR') {
          out.flush()
          if ([...el.cells].some(cell => cell.querySelector('table,h1,h2,h3,ul,p + p'))) return [...el.cells].forEach(cell => inside(cell, '', out))
          const cells = [...el.cells].map(cell => {
            const own = reader()
            children(cell, own)
            own.flush()
            return own.lines.join(' ')
          })
          if (cells.filter(Boolean).length === 1) out.lines.push(cells.find(Boolean))
          else if (cells.some(Boolean)) out.lines.push('| ' + cells.join(' | ') + ' |')
          return
        }
        if (tag === 'PRE') {
          out.flush()
          el.innerText.split('\n').slice(0, 200).forEach(text => { if (text.trim()) out.lines.push('    ' + clip(text, 300)) })
          return
        }
        if (tag === 'IMG') { const alt = clean(el.alt); if (alt) out.mark(`(picture ${quote(alt)})`); return }
        if (tag.toLowerCase() === 'svg') { const title = clean(el.querySelector('title')?.textContent); if (title) out.mark(`(picture ${quote(title)})`); return }
        if (tag === 'CANVAS') return out.mark(`(canvas ${el.width}x${el.height}, use browser_look to see it)`)
        if (tag === 'VIDEO' || tag === 'AUDIO') return out.mark(`(${tag.toLowerCase()} ${el.paused ? 'paused' : 'playing'})`)
        if (tag === 'IFRAME') {
          let inner = null
          try { inner = el.contentDocument } catch {}
          out.flush()
          if (inner && inner.body) { watch(inner); children(inner.body, out); return out.flush() }
          if (el.offsetWidth > 20 && el.offsetHeight > 20 && el.src) out.lines.push(`(embedded page from ${new URL(el.src, location.href).host}, its text cannot be read, use browser_look)`)
          return
        }
        const role = el.getAttribute('role')
        if ((tag === 'DIALOG' && el.open) || role === 'dialog' || role === 'alertdialog') {
          out.flush()
          out.lines.push(`(dialog ${quote(nameOf(el))} is open)`)
        }
        if (role === 'heading') return inside(el, '#'.repeat(Math.min(+el.getAttribute('aria-level') || 2, 6)) + ' ', out)
        if (block) out.flush()
        children(el, out)
        if (block) out.flush()
      }

      const notes = () => {
        const out = []
        const root = document.scrollingElement || document.documentElement
        const extra = root.scrollWidth - innerWidth
        if (extra > 2) {
          const wide = [...document.querySelectorAll('body *')].slice(0, 5000).filter(el => el.getBoundingClientRect().right + scrollX > innerWidth + 2)
          const last = wide.find(el => ![...el.children].some(child => wide.includes(child)))
          const name = last ? last.tagName.toLowerCase() + (last.id ? '#' + last.id : '') + [...last.classList].slice(0, 3).map(c => '.' + c).join('') : ''
          out.push(`the page is ${extra} px wider than the window${name ? `, because of ${name}` : ''}`)
        }
        const broken = [...document.images].filter(image => image.complete && !image.naturalWidth && image.getAttribute('src'))
        if (broken.length) out.push(`${broken.length} pictures did not load: ${broken.slice(0, 3).map(image => clip(image.getAttribute('src'), 80)).join(', ')}`)
        return out
      }

      const get = id => {
        const el = elements.get(id)?.deref()
        if (!el || !el.isConnected) throw new Error(`[${id}] is no longer on the page. Read the page again`)
        return el
      }
      const offset = el => {
        let x = 0, y = 0, view = el.ownerDocument.defaultView
        while (view && view !== window && view.frameElement) {
          const box = view.frameElement.getBoundingClientRect()
          x += box.left + view.frameElement.clientLeft
          y += box.top + view.frameElement.clientTop
          view = view.parent
        }
        return { x, y }
      }
      const boxOf = el => {
        const box = el.getClientRects()[0] || el.getBoundingClientRect()
        const move = offset(el)
        return { x: box.left + move.x, y: box.top + move.y, width: box.width, height: box.height }
      }
      const contains = (outer, inner) => {
        for (let node = inner; node; node = parentOf(node)) if (node === outer) return true
        return false
      }
      const topAt = (el, x, y) => {
        let top = el.ownerDocument.elementFromPoint(x, y)
        while (top && top.shadowRoot) {
          const deeper = top.shadowRoot.elementFromPoint(x, y)
          if (!deeper || deeper === top) break
          top = deeper
        }
        return top
      }
      const brief = el => {
        const id = numbers.get(el)
        const name = clip(clean(el.getAttribute('aria-label') || el.innerText), 50)
        return `${id ? `[${id}] ` : ''}${el.tagName.toLowerCase()}${el.id ? '#' + el.id : ''}${el.classList[0] ? '.' + el.classList[0] : ''}${name ? ` "${name}"` : ''}`
      }
      const reach = (el, id) => {
        if (el.disabled || el.getAttribute('aria-disabled') === 'true') throw new Error(`[${id}] is disabled`)
        const box = el.getClientRects()[0] || el.getBoundingClientRect()
        if (box.width < 2 || box.height < 2) return { x: box.left, y: box.top }
        const x = box.left + box.width / 2, y = box.top + box.height / 2
        const top = topAt(el, x, y)
        const labelled = top && el.labels && [...el.labels].some(label => contains(label, top))
        if (top && !contains(el, top) && !contains(top, el) && !labelled) throw new Error(`[${id}] is covered by ${brief(top)}. Close or use that first`)
        return { x, y }
      }
      const local = () => location.protocol === 'file:' || /^(localhost|127\.0\.0\.1|\[::1\]|0\.0\.0\.0|.*\.localhost)$/.test(location.hostname)
      const secret = el => el.type === 'password' || /(^|\s)(cc-|one-time-code|current-password|new-password)/.test(el.getAttribute('autocomplete') || '')
      const active = () => {
        let el = document.activeElement
        while (el) {
          let inner = el.shadowRoot && el.shadowRoot.activeElement
          if (!inner && el.tagName === 'IFRAME') { try { inner = el.contentDocument && el.contentDocument.activeElement } catch {} }
          if (!inner) break
          el = inner
        }
        return el || document.body
      }
      const pointer = (el, type, at, extra = {}) => {
        const view = el.ownerDocument.defaultView
        const Kind = type.startsWith('pointer') ? view.PointerEvent : view.MouseEvent
        const quiet = type.endsWith('enter') || type.endsWith('leave')
        return el.dispatchEvent(new Kind(type, {
          bubbles: !quiet, cancelable: !quiet, composed: true, view, clientX: at.x, clientY: at.y, button: 0,
          buttons: type.endsWith('down') ? 1 : 0, detail: type.startsWith('pointer') ? 0 : 1, pointerId: 1, pointerType: 'mouse', isPrimary: true, ...extra,
        }))
      }
      const over = (el, at) => ['pointerover', 'pointerenter', 'mouseover', 'mouseenter', 'pointermove', 'mousemove'].forEach(type => pointer(el, type, at))
      const click = (el, at) => {
        over(el, at)
        const go = pointer(el, 'pointerdown', at)
        const focus = pointer(el, 'mousedown', at)
        if (go && focus) {
          const target = el.closest('a[href],button,input,select,textarea,summary,[tabindex],[contenteditable]')
          if (target) target.focus({ preventScroll: true })
          else if (active() !== document.body) active().blur()
        }
        pointer(el, 'pointerup', at)
        pointer(el, 'mouseup', at)
        el.click ? el.click() : pointer(el, 'click', at)
      }
      const changed = el => {
        el.dispatchEvent(new Event('input', { bubbles: true, composed: true }))
        el.dispatchEvent(new Event('change', { bubbles: true }))
      }
      const fill = (el, text, id) => {
        if (secret(el) && !local()) throw new Error(`[${id}] takes a password, code or card number. Ask the user to fill it in the browser panel`)
        if (el.readOnly) throw new Error(`[${id}] is read only`)
        el.focus({ preventScroll: true })
        if (el.isContentEditable) {
          const doc = el.ownerDocument
          const range = doc.createRange()
          range.selectNodeContents(el)
          const selection = doc.defaultView.getSelection()
          selection.removeAllRanges()
          selection.addRange(range)
          doc.execCommand(text ? 'insertText' : 'delete', false, text)
          return
        }
        if (!['INPUT', 'TEXTAREA'].includes(el.tagName)) throw new Error(`[${id}] is not a text field`)
        if (['checkbox', 'radio', 'file', 'button', 'submit'].includes(el.type)) throw new Error(`[${id}] is not a text field`)
        const proto = el.tagName === 'INPUT' ? el.ownerDocument.defaultView.HTMLInputElement : el.ownerDocument.defaultView.HTMLTextAreaElement
        Object.getOwnPropertyDescriptor(proto.prototype, 'value').set.call(el, text)
        el.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertText', data: text }))
        el.dispatchEvent(new Event('change', { bubbles: true }))
        if (text && !el.value) throw new Error(`[${id}] did not accept "${clip(text, 40)}"${el.type === 'date' ? ', use YYYY-MM-DD' : ''}`)
      }
      const CODES = { Enter: 13, Escape: 27, Tab: 9, Backspace: 8, Delete: 46, ' ': 32, ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, PageUp: 33, PageDown: 34, Home: 36, End: 35 }
      const press = (el, combo) => {
        const parts = combo.length > 1 ? combo.split('+').filter(Boolean) : [combo]
        let key = parts.pop() || '+'
        key = { Space: ' ', Esc: 'Escape', Return: 'Enter', Up: 'ArrowUp', Down: 'ArrowDown', Left: 'ArrowLeft', Right: 'ArrowRight' }[key] || key
        const has = (...names) => parts.some(part => names.includes(part.toLowerCase()))
        const meta = has('meta', 'cmd', 'command'), ctrl = has('ctrl', 'control'), alt = has('alt', 'option'), shift = has('shift')
        if (key.length === 1 && shift) key = key.toUpperCase()
        const code = key.length === 1 && /[a-z]/i.test(key) ? 'Key' + key.toUpperCase() : /^\d$/.test(key) ? 'Digit' + key : key === ' ' ? 'Space' : key
        const number = CODES[key] || (key.length === 1 ? key.toUpperCase().charCodeAt(0) : 0)
        const make = type => new KeyboardEvent(type, { key, code, keyCode: number, which: number, metaKey: meta, ctrlKey: ctrl, altKey: alt, shiftKey: shift, bubbles: true, cancelable: true, composed: true })
        const go = el.dispatchEvent(make('keydown'))
        const field = ['INPUT', 'TEXTAREA'].includes(el.tagName) || el.isContentEditable
        const typing = field && !['checkbox', 'radio', 'button', 'submit', 'file', 'range'].includes(el.type)
        if (go && !meta && !ctrl && !alt) {
          const accepted = key === 'Enter' || key.length === 1 ? el.dispatchEvent(make('keypress')) : true
          if (accepted) {
            const doc = el.ownerDocument
            if (key === 'Enter') {
              if (el.tagName === 'TEXTAREA' || el.isContentEditable) doc.execCommand(el.isContentEditable ? 'insertParagraph' : 'insertText', false, '\n')
              else if (typing && el.form) {
                const button = [...el.form.elements].find(item => item.type === 'submit' && !item.disabled)
                button ? button.click() : el.form.requestSubmit()
              } else if (el.matches('a[href],button,summary,input[type=submit],input[type=button]')) el.click()
            } else if (key === ' ' && !typing && el.matches('button,summary,input')) el.click()
            else if (key.length === 1 && typing) {
              if (secret(el) && !local()) throw new Error('This field takes a password or a card number. Ask the user to fill it in the browser panel')
              doc.execCommand('insertText', false, key)
            } else if (key === 'Backspace' && typing) doc.execCommand('delete')
            else if (key === 'Delete' && typing) doc.execCommand('forwardDelete')
            else if (key === 'Tab') {
              const list = [...doc.querySelectorAll('a[href],button,input,select,textarea,summary,[tabindex],[contenteditable]')]
                .filter(item => item.tabIndex >= 0 && !item.disabled && item.type !== 'hidden' && item.getClientRects().length)
              const target = list[(list.indexOf(el) + (shift ? -1 : 1) + list.length) % list.length]
              if (target) target.focus()
            } else if (key === 'Escape') {
              const modal = [...doc.querySelectorAll('dialog[open]')].pop()
              if (modal && modal.dispatchEvent(new Event('cancel', { cancelable: true }))) modal.close()
            } else if (!typing && ['PageDown', 'PageUp', 'Home', 'End'].includes(key)) scroll(null, { PageDown: 'down', PageUp: 'up', Home: 'top', End: 'bottom' }[key])
          }
        }
        ;(el.isConnected ? el : document.body).dispatchEvent(make('keyup'))
      }
      const scroll = (el, way) => {
        let box = document.scrollingElement || document.documentElement
        for (let node = el; node; node = parentOf(node)) {
          if (node.scrollHeight > node.clientHeight + 4 && /auto|scroll/.test(styleOf(node).overflowY)) { box = node; break }
        }
        const before = box.scrollTop
        const tall = box === document.scrollingElement ? innerHeight : box.clientHeight
        const to = { top: 0, bottom: box.scrollHeight, up: before - tall * 0.85, down: before + tall * 0.85 }[way || 'down']
        if (to === undefined) throw new Error('scroll takes down, up, top or bottom')
        box.scrollTo({ top: to, behavior: 'instant' })
        box.dispatchEvent(new Event('scroll', { bubbles: true }))
      }
      const choose = (el, text, id) => {
        if (el.tagName !== 'SELECT') throw new Error(`[${id}] is not a native list. Click it, then click the option`)
        const wanted = clean(text).toLowerCase()
        const list = [...el.options]
        const option = list.find(o => clean(o.label).toLowerCase() === wanted || o.value.toLowerCase() === wanted) || list.find(o => clean(o.label).toLowerCase().includes(wanted))
        if (!option) throw new Error(`[${id}] has no option "${clip(text, 40)}". Options: ${list.slice(0, 20).map(o => clean(o.label)).join(' | ')}`)
        el.focus({ preventScroll: true })
        option.selected = true
        changed(el)
      }

      globalThis.bax = {
        quiet: () => performance.now() - touched,
        read() {
          budget = 60000
          const out = reader()
          if (document.body) children(document.body, out)
          out.flush()
          const lines = out.lines.map(line => clip(line, 1500))
          if (budget <= 0) lines.push('(the page is too large, the rest is left out)')
          const root = document.scrollingElement || document.documentElement
          return { title: clip(clean(document.title), 200), url: location.href, width: innerWidth, height: innerHeight, top: Math.round(root.scrollTop), full: root.scrollHeight, lines, notes: notes() }
        },
        place(id) {
          const el = get(id)
          const box = boxOf(el)
          if (box.y < 0 || box.x < 0 || box.y + box.height > innerHeight || box.x + box.width > innerWidth) el.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' })
          return { box: boxOf(el), name: clip(nameOf(el), 60) }
        },
        step(step) {
          const id = step.ref
          const text = step.text === undefined || step.text === null ? '' : String(step.text)
          const el = id ? get(id) : null
          if (!el && ['click', 'type', 'select', 'hover'].includes(step.action)) throw new Error(`${step.action} needs ref, the number of an element`)
          switch (step.action) {
            case 'click': click(el, reach(el, id)); break
            case 'hover': over(el, reach(el, id)); break
            case 'type': fill(el, text, id); if (step.enter) press(el, 'Enter'); break
            case 'select': choose(el, text, id); break
            case 'press': if (el) el.focus({ preventScroll: true }); press(el || active(), text || 'Enter'); break
            case 'scroll': scroll(el, text); break
            default: throw new Error(`there is no step called ${step.action}`)
          }
          return true
        },
        typed: () => [...document.querySelectorAll('input, textarea, select, [contenteditable=""], [contenteditable=true]')].some(el => {
          if (el.isContentEditable) return el.innerText.trim() !== ''
          if (el.type === 'hidden' || el.type === 'submit' || el.type === 'button') return false
          if (el.type === 'checkbox' || el.type === 'radio') return el.checked !== el.defaultChecked
          if (el.tagName === 'SELECT') return [...el.options].some(option => option.selected !== option.defaultSelected) && el.selectedIndex > 0
          return el.value !== el.defaultValue
        }),
        has: text => clean(document.body ? document.body.innerText : '').toLowerCase().includes(clean(text).toLowerCase()),
        marks() {
          const out = []
          for (const [id, ref] of elements) {
            const el = ref.deref()
            if (!el || !el.isConnected) { elements.delete(id); continue }
            const box = boxOf(el)
            if (box.width < 4 || box.height < 4 || box.y + box.height < 0 || box.y > innerHeight || box.x + box.width < 0 || box.x > innerWidth) continue
            const at = el.getClientRects()[0]
            const top = topAt(el, at.left + at.width / 2, at.top + at.height / 2)
            if (top && (contains(el, top) || contains(top, el))) out.push({ id, ...box })
          }
          return out
        },
      }
    })()
    """#
}
