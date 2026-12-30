enum CanvasScript {
    static let editor = #"""
(() => {
if (window.bax) return true
const post = (message) => webkit.messageHandlers.baxCanvas.postMessage(message)
const doc = document, root = doc.documentElement
const GAP = 140, SNAP = 6, ROUND = 32
const MAKERS = ['text', 'frame', 'sticky', 'pen', 'shape', 'circle', 'line']
let tool = 'select', page = '', pages = [], groups = [], air = 430
let word = 'screen', deck = false
let picked = [], hovered = null, editing = null, drag = null, serial = 1
let zoom = 1, panX = 60, panY = 60, places = new Map()
let undo = [], redo = [], before = null, lastEdit = { key: '', at: 0 }
let dirty = 0, telling = 0, spaced = false, source = ''

const host = doc.createElement('div')
host.setAttribute('data-bax', '')
const shade = host.attachShadow({ mode: 'open' })
shade.innerHTML = `<style>
:host{all:initial;--ink:#1d1d1f;--soft:#77777c;--edge:rgb(0 0 0/.14)}
@media (prefers-color-scheme:dark){:host{--ink:#f5f5f7;--soft:#98989d;--edge:rgb(255 255 255/.16)}}
#top{position:fixed;inset:0;pointer-events:none;overflow:hidden;font:500 12px -apple-system,system-ui;z-index:2147483647}
.box{position:absolute;box-sizing:border-box;border:1.5px solid #6a4fc0}
.box.many{border-style:solid;border-width:1px}
.hover{position:absolute;box-sizing:border-box;border:1px solid #6a4fc0;opacity:.7}
.dot{position:absolute;width:9px;height:9px;margin:-5px 0 0 -5px;box-sizing:border-box;background:#fff;border:1.5px solid #6a4fc0;border-radius:3px;pointer-events:auto}
.line{position:absolute;background:#e0409a}
.drop{position:absolute;background:#6a4fc0;border-radius:2px}
.edge{position:absolute;box-sizing:border-box;border:1px solid var(--edge)}
.name{position:absolute;display:flex;align-items:center;height:22px;font-size:13px;color:var(--soft);pointer-events:none}
.name span{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;pointer-events:auto;cursor:default}
.name.on{color:#6a4fc0}
.play{width:20px;height:20px;display:grid;place-items:center;pointer-events:auto;border-radius:6px;cursor:pointer!important}
.play:hover{background:var(--edge)}
.play svg{pointer-events:none}
.title{position:absolute;white-space:nowrap;font-weight:650;font-size:15px;color:var(--ink);pointer-events:auto;cursor:default}
.make{position:absolute;box-sizing:border-box;border:1.5px solid #6a4fc0;background:rgb(106 79 192/.12)}
.size{position:absolute;padding:3px 8px;border-radius:99px;background:#6a4fc0;color:#fff;transform:translateX(-50%);white-space:nowrap;font-variant-numeric:tabular-nums}
.pin{position:absolute;width:22px;height:22px;margin:-11px 0 0 -11px;border-radius:99px 99px 99px 4px;background:#6a4fc0;color:#fff;display:grid;place-items:center;font-weight:600;font-size:11px}
</style><div id="top"></div>`
const top = shade.getElementById('top')

const look = doc.createElement('style')
look.setAttribute('data-bax', '')
const boardLook = doc.createElement('style')
boardLook.setAttribute('data-bax', '')
const toolLook = doc.createElement('style')
toolLook.setAttribute('data-bax', '')

const style = (el) => getComputedStyle(el)
const every = () => [...doc.querySelectorAll(`[data-${word}]`)]
const stickies = () => [...doc.querySelectorAll('[data-sticky]')]
const tabOf = (el) => el.dataset.tab || 'Page 1'
const boards = () => every().filter((el) => tabOf(el) === page)
const boardOf = (el) => el?.closest?.(`[data-${word}],[data-sticky]`)
const isBoard = (el) => el?.hasAttribute?.(`data-${word}`)
const skip = (el) => !el || el.matches('script,style,link,meta,template,br,[data-notes],[data-bax]')
const kids = (el) => el.tagName === 'svg' || el.tagName === 'SVG' ? [] : [...el.children].filter((k) => !skip(k))
const hasText = (el) => [...el.childNodes].some((n) => n.nodeType === 3 && n.data.trim())
const inlineIn = (el) => el.parentElement && !isBoard(el) && style(el).display === 'inline' && hasText(el.parentElement)
const free = (el) => ['absolute', 'fixed'].includes(style(el).position)
const number = (text) => parseFloat(text) || 0
const round = (value) => Math.round(value * 10) / 10

const mark = (el) => {
  if (!el.dataset.baxId) el.dataset.baxId = String(serial++)
  return el.dataset.baxId
}
const byId = (id) => doc.querySelector(`[data-bax-id="${id}"]`)

const label = (el) => {
  if (isBoard(el)) return el.getAttribute(`data-${word}`) || word
  if (el.dataset.name) return el.dataset.name
  if (hasText(el)) return el.textContent.trim().replace(/\s+/g, ' ').slice(0, 40)
  if (el.tagName === 'IMG') return el.alt || 'Picture'
  const known = { svg: 'Icon', BUTTON: 'Button', A: 'Link', UL: 'List', OL: 'List', LI: 'Item', NAV: 'Navigation', HEADER: 'Header', FOOTER: 'Footer', MAIN: 'Main', FORM: 'Form', INPUT: 'Field', TABLE: 'Table', VIDEO: 'Video', CANVAS: 'Drawing', HR: 'Line' }
  if (known[el.tagName]) return known[el.tagName]
  const word_ = [...el.classList].find((c) => /^[a-z][a-z-]{2,20}$/i.test(c))
  if (word_) return word_.replace(/-/g, ' ').replace(/^./, (c) => c.toUpperCase())
  return kids(el).length ? 'Group' : 'Shape'
}
const sort = (el) => {
  if (isBoard(el)) return 'board'
  if (el.tagName === 'IMG') return 'picture'
  if (el.tagName === 'svg') return 'icon'
  if (hasText(el)) return 'text'
  return kids(el).length ? 'group' : 'shape'
}

const layers = () => {
  const out = []
  const walk = (el, depth, parent) => {
    if (out.length > 1500) return
    const id = mark(el), inside = kids(el).filter((k) => !inlineIn(k))
    out.push({ id, parent, depth, name: label(el), kind: sort(el), children: inside.length, hidden: el.style.display === 'none' })
    inside.forEach((k) => walk(k, depth + 1, id))
  }
  boards().forEach((b) => walk(b, 0, ''))
  return out
}

const flow = (list, across, gapX, gapY) => {
  let x = 0, y = 0, tall = 0, wide = 0
  const spots = list.map(({ width, height }) => {
    if (x > 0 && x + width > across) {
      x = 0
      y += tall + gapY
      tall = 0
    }
    const out = [x, y]
    x += width + gapX
    wide = Math.max(wide, x - gapX)
    tall = Math.max(tall, height)
    return out
  })
  return { spots, width: wide, height: y + tall }
}
const phone = (el) => !deck && !el.hasAttribute('data-page') && el.offsetWidth <= 500 && el.offsetHeight > 500
const arrange = () => {
  pages = [...new Set(every().map(tabOf))]
  if (!pages.includes(page)) page = pages[0] || 'Page 1'
  for (const el of [...every(), ...stickies()]) el.toggleAttribute('data-bax-away', tabOf(el) !== page)
  places = new Map()
  const list = boards(), sizes = new Map(list.map((el) => [el, { width: el.offsetWidth, height: el.offsetHeight }]))
  const area = (items) => items.reduce((sum, i) => sum + i.width * i.height, 0)
  const unit = deck ? 1 : Math.min(2, Math.max(0.7, list.reduce((sum, el) => sum + sizes.get(el).height, 0) / Math.max(1, list.length) / 844))
  air = 430 * unit
  const found = new Map()
  for (const el of list) {
    const name = el.dataset.section || ''
    found.set(name, [...(found.get(name) || []), el])
  }
  groups = [...found].map(([name, items]) => ({ name, list: items }))
  const named = groups.some((g) => g.name), gapX = deck ? GAP : 80 * unit, gapY = deck ? GAP : 190 * unit
  let below = 0
  const loose = groups.map((g) => g.list.filter((el) => {
    if (el.dataset.x === undefined || el.dataset.y === undefined || deck) return true
    const at = [number(el.dataset.x), number(el.dataset.y)]
    places.set(el, at)
    below = Math.max(below, at[1] + sizes.get(el).height + 430 * unit)
    return false
  })).filter((items) => items.length)
  const blocks = loose.map((items) => {
    const all = items.map((el) => sizes.get(el))
    const across = deck ? Math.max(1, Math.ceil(Math.sqrt(all.length))) * (1280 + GAP) : Math.sqrt(area(all)) * (named ? 3.2 : 2.2)
    return { items, ...flow(all, across, gapX, gapY) }
  })
  const outer = flow(blocks, Math.max(Math.sqrt(area(blocks)) * 2.1, ...blocks.map((b) => b.width)), 240 * unit, 430 * unit)
  blocks.forEach((b, i) => b.items.forEach((el, k) => places.set(el, [outer.spots[i][0] + b.spots[k][0], below + outer.spots[i][1] + b.spots[k][1]])))
  let css = ''
  list.forEach((el, i) => {
    el.dataset.baxBoard = i
    const [left, up] = places.get(el)
    css += `[data-bax-board="${i}"]{left:${left}px!important;top:${up}px!important;${phone(el) ? `clip-path:inset(0 round ${ROUND}px)` : ''}}\n`
  })
  every().forEach((el) => { if (tabOf(el) !== page) delete el.dataset.baxBoard })
  if (boardLook.textContent !== css) boardLook.textContent = css
}

const move = () => {
  doc.body.style.setProperty('transform', `translate(${panX}px,${panY}px) scale(${zoom})`, 'important')
  draw()
}
const box = (el) => el.getBoundingClientRect()

let drawing = 0
const draw = () => {
  if (drawing) return
  drawing = requestAnimationFrame(() => {
    drawing = 0
    paint()
  })
}
const piece = (kind, rect, extra = '') => `<div class="${kind}" style="left:${rect.x}px;top:${rect.y}px;width:${rect.width}px;height:${rect.height}px;${extra}"></div>`
let guides = [], drop = null, pins = []
const paint = () => {
  picked = picked.filter((el) => el.isConnected)
  let html = ''
  const small = Math.max(0.55, Math.min(1, air * zoom / 88))
  const plain = (text) => text.replace(/[<&]/g, '')
  for (const el of boards()) {
    const b = box(el)
    html += piece('edge', b, `border-radius:${phone(el) ? ROUND * zoom : 0}px`)
    if (b.width < 30) continue
    html += `<div class="name${picked.includes(el) ? ' on' : ''}" style="left:${b.x}px;top:${b.y - 24 - 2 * small}px;width:${b.width}px;font-size:${13 * small}px"><span data-board="${mark(el)}">${plain(label(el))}</span>${b.width < 56 ? '' : `<div class="play" data-play="${mark(el)}" title="Preview"><svg width="10" height="11" viewBox="0 0 10 11"><path d="M1.2 1.3v8.4L8.8 5.5z" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linejoin="round"/></svg></div>`}</div>`
  }
  groups.forEach((g, i) => {
    if (!g.name) return
    const all = g.list.map(box), x = Math.min(...all.map((b) => b.x)), y = Math.min(...all.map((b) => b.y)), up = Math.max(...all.map((b) => b.width)) < 30 ? 24 : 58
    html += `<div class="title" data-section="${i}" style="left:${x}px;top:${y - up * small}px;font-size:${15 * small}px">${plain(g.name)}</div>`
  })
  if (drag?.kind === 'make' && drag.moved) {
    if (tool === 'pen') html += `<svg style="position:absolute;inset:0;width:100%;height:100%"><path d="M${drag.points.map((p) => p.join(' ')).join('L')}" fill="none" stroke="#6a4fc0" stroke-width="${4 * zoom}" stroke-linecap="round" stroke-linejoin="round"/></svg>`
    else html += piece('make', span(drag.at, drag.now), tool === 'circle' ? 'border-radius:50%' : '')
  }
  if (hovered?.isConnected && !picked.includes(hovered) && !drag && !editing) html += piece('hover', box(hovered))
  for (const el of picked) html += piece(picked.length > 1 ? 'box many' : 'box', box(el))
  if (picked.length === 1 && !editing) {
    const b = box(picked[0]), mid = [b.x + b.width / 2, b.y + b.height / 2]
    if (drag?.kind !== 'move' && !(deck && isBoard(picked[0]))) {
      const spots = { nw: [b.x, b.y], ne: [b.right, b.y], sw: [b.x, b.bottom], se: [b.right, b.bottom] }
      if (b.width > 40) Object.assign(spots, { n: [mid[0], b.y], s: [mid[0], b.bottom] })
      if (b.height > 40) Object.assign(spots, { w: [b.x, mid[1]], e: [b.right, mid[1]] })
      for (const [way, at] of Object.entries(spots)) html += `<div class="dot" data-way="${way}" style="left:${at[0]}px;top:${at[1]}px;cursor:${way.length > 1 ? (way === 'nw' || way === 'se' ? 'nwse' : 'nesw') : 'ns'.includes(way) ? 'ns' : 'ew'}-resize"></div>`
    }
    if (drag?.moved) html += `<div class="size" style="left:${mid[0]}px;top:${b.bottom + 8}px">${Math.round(b.width / zoom)} × ${Math.round(b.height / zoom)}</div>`
  }
  for (const g of guides) html += piece('line', g)
  if (drop) html += piece('drop', drop.rect)
  pins.forEach((p) => {
    const el = byId(p.id)
    if (el && box(el).width) html += `<div class="pin" style="left:${box(el).right}px;top:${box(el).y}px">${p.number}</div>`
  })
  top.innerHTML = html
  tell()
}

const tell = () => {
  if (telling) return
  telling = requestAnimationFrame(() => {
    telling = 0
    post({ kind: 'state', state: state() })
  })
}
const family = (text) => text.split(',')[0].trim().replace(/^["']|["']$/g, '')
const hex = (text) => {
  const p = text.match(/[\d.]+/g)?.map(Number)
  if (!p || !text.startsWith('rgb')) return text === 'transparent' ? '#00000000' : text
  const two = (n) => Math.round(n).toString(16).padStart(2, '0')
  return '#' + two(p[0]) + two(p[1]) + two(p[2]) + two((p[3] ?? 1) * 255)
}
const state = () => {
  const out = { picked: picked.map(mark), zoom, canUndo: undo.length > 0, canRedo: redo.length > 0, editing: !!editing, tool }
  const el = picked[0]
  if (!el) return out
  const all = picked.map(box), x = Math.min(...all.map((b) => b.x)), y = Math.min(...all.map((b) => b.y))
  out.anchor = { x, y, width: Math.max(...all.map((b) => b.right)) - x, height: Math.max(...all.map((b) => b.bottom)) - y }
  const s = style(el), b = box(el), parent = isBoard(el) ? null : box(el.offsetParent || el.parentElement)
  out.name = label(el)
  out.kind = sort(el)
  out.board = mark(boardOf(el) || el)
  out.at = every().indexOf(boardOf(el))
  out.free = !isBoard(el) && free(el)
  out.flexible = s.display.includes('flex')
  out.box = { x: parent ? round((b.x - parent.x) / zoom) : 0, y: parent ? round((b.y - parent.y) / zoom) : 0, width: round(b.width / zoom), height: round(b.height / zoom) }
  out.go = el.dataset.go || ''
  out.style = {
    color: hex(s.color), background: hex(s.backgroundColor), family: family(s.fontFamily), size: number(s.fontSize),
    weight: number(s.fontWeight), line: s.lineHeight === 'normal' ? 1.2 : round(number(s.lineHeight) / number(s.fontSize)),
    spacing: number(s.letterSpacing), align: s.textAlign === 'start' ? 'left' : s.textAlign, radius: number(s.borderTopLeftRadius),
    border: s.borderTopStyle === 'none' ? 0 : number(s.borderTopWidth), borderColor: hex(s.borderTopColor), opacity: number(s.opacity),
    padX: number(s.paddingLeft), padY: number(s.paddingTop), gap: number(s.columnGap), direction: s.flexDirection,
    justify: s.justifyContent, items: s.alignItems, picture: s.backgroundImage !== 'none', italic: s.fontStyle === 'italic',
  }
  return out
}
const tellTree = () => {
  let controls = []
  try { controls = JSON.parse(scripts.find((s) => /^<script[^>]*\bid=["']?controls\b/i.test(s))?.replace(/^<script[^>]*>|<\/script\s*>$/gi, '') || '[]') } catch {}
  controls = (Array.isArray(controls) ? controls : []).filter((c) => c?.name && /^--[\w-]+$/.test(c.var)).slice(0, 12).map((c) => ({
    name: String(c.name), variable: c.var, type: c.type || 'color', min: Number(c.min ?? 0), max: Number(c.max ?? 100), unit: c.unit || '',
    options: (c.options || []).map((o) => ({ name: String(o.name ?? o), value: String(o.value ?? o) })),
    value: value(c.var),
  }))
  const notes = Object.fromEntries(boards().map((b) => [mark(b), b.querySelector('[data-notes]')?.textContent.trim() || '']))
  post({ kind: 'tree', layers: layers(), controls, notes, pages, page })
}
const value = (name) => {
  const probe = style(root).getPropertyValue(name).trim()
  if (!/^(#|rgb|hsl|oklch|[a-z]+$)/i.test(probe)) return probe
  const test = doc.createElement('i')
  test.style.color = probe
  if (!test.style.color) return probe
  host.append(test)
  const out = hex(getComputedStyle(test).color)
  test.remove()
  return out
}

let scripts = []
const tags = /<[a-z][^>]*>/gi
const hide = (html) => {
  scripts = []
  return html.replace(/<script\b[\s\S]*?<\/script\s*>/gi, (all) => `<meta data-keep-script="${scripts.push(all) - 1}">`)
    .replace(tags, (tag) => tag.replace(/\son([a-z]+\s*=)/gi, ' data-keep-on$1'))
}
const unhide = (html) => html.replace(tags, (tag) => tag.replace(/\sdata-keep-on([a-z]+=)/g, ' on$1'))
  .replace(/<meta data-keep-script="(\d+)">/g, (_, at) => scripts[at] ?? '')
const pack = () => {
  const copy = root.cloneNode(true)
  copy.querySelectorAll('[data-bax]').forEach((n) => n.remove())
  for (const el of [copy, ...copy.querySelectorAll('*')]) {
    for (const a of [...el.attributes]) if (a.name.startsWith('data-bax') || a.name === 'contenteditable') el.removeAttribute(a.name)
  }
  const body = copy.querySelector('body')
  body.style.removeProperty('transform')
  for (const el of [copy, ...copy.querySelectorAll('[style=""]')]) if (!el.getAttribute('style')) el.removeAttribute('style')
  if (!body.getAttribute('style')) body.removeAttribute('style')
  return '<!DOCTYPE html>\n' + unhide(copy.outerHTML) + '\n'
}
const shot = () => ({ body: doc.body.innerHTML, root: root.getAttribute('style') })
const same = (a, b) => a.body === b.body && a.root === b.root
const put = (snap) => {
  const ids = picked.map((el) => el.dataset.baxId)
  doc.body.innerHTML = snap.body
  snap.root ? root.setAttribute('style', snap.root) : root.removeAttribute('style')
  picked = ids.map(byId).filter(Boolean)
  hovered = null
  const was = page
  settle()
  if (page !== was) begin()
}
const changed = () => {
  clearTimeout(dirty)
  dirty = setTimeout(() => {
    dirty = 0
    post({ kind: 'change', html: pack() })
  }, 350)
}
const settle = () => {
  arrange()
  draw()
  tellTree()
  changed()
}
const edit = (work, key = '') => {
  const old = shot(), now = Date.now()
  const again = key && lastEdit.key === key && now - lastEdit.at < 900
  work()
  if (same(old, shot())) return
  if (!again) undo.push(old)
  if (undo.length > 150) undo.shift()
  redo = []
  lastEdit = { key, at: now }
  settle()
}

const pick = (list, quiet = false) => {
  picked = list.filter(Boolean)
  draw()
  if (!quiet && picked[0]) reveal(picked[0])
}
const reveal = (el) => {
  const b = box(el), w = innerWidth, h = innerHeight
  if (b.right > 20 && b.x < w - 20 && b.bottom > 20 && b.y < h - 20) return
  panX += w / 2 - (b.x + b.width / 2)
  panY += h / 2 - (b.y + b.height / 2)
  move()
}
const hit = (x, y) => {
  let el = doc.elementsFromPoint(x, y).find((e) => e !== host && boardOf(e) && !skip(e))
  if (!el) return null
  const icon = el.closest('svg')
  if (icon) el = icon
  while (inlineIn(el)) el = el.parentElement
  return el
}

const fit = (list) => {
  const all = list?.length ? list : [...boards(), ...stickies().filter((el) => tabOf(el) === page)]
  if (!all.length) return
  const rects = all.map((el) => {
    const b = box(el)
    return [(b.x - panX) / zoom, (b.y - panY) / zoom, (b.right - panX) / zoom, (b.bottom - panY) / zoom]
  })
  const x = Math.min(...rects.map((r) => r[0])), y = Math.min(...rects.map((r) => r[1]))
  const w = Math.max(...rects.map((r) => r[2])) - x, h = Math.max(...rects.map((r) => r[3])) - y
  zoom = Math.min(2, Math.max(0.05, Math.min((innerWidth - 80) / w, (innerHeight - 180) / h)))
  panX = (innerWidth - w * zoom) / 2 - x * zoom
  panY = (innerHeight - 180 - h * zoom) / 2 + 100 - y * zoom
  move()
}
const begin = () => {
  fit()
  const first = boards()[0]
  if (!first || zoom > (deck ? 0.16 : 60 / first.offsetWidth)) return
  fit(groups[0].list)
  zoom = Math.min(0.5, Math.max(zoom, 90 / first.offsetWidth))
  const [x, y] = places.get(first)
  panX = 40 - x * zoom
  panY = 90 - y * zoom
  move()
}
const zoomAt = (next, x = innerWidth / 2, y = innerHeight / 2) => {
  next = Math.min(8, Math.max(0.05, next))
  panX = x - (x - panX) * (next / zoom)
  panY = y - (y - panY) * (next / zoom)
  zoom = next
  move()
}

const write = (el, all = true) => {
  if (!el || !hasText(el) && el.textContent.trim() && kids(el).length) return
  if (['IMG', 'svg', 'INPUT', 'CANVAS', 'VIDEO'].includes(el.tagName)) return
  before = shot()
  editing = el
  el.setAttribute('contenteditable', el.children.length ? 'true' : 'plaintext-only')
  el.spellcheck = false
  el.style.setProperty('outline', 'none')
  el.focus()
  if (all) getSelection().selectAllChildren(el)
  draw()
}
const finish = () => {
  if (!editing) return
  const el = editing
  editing = null
  el.removeAttribute('contenteditable')
  el.removeAttribute('spellcheck')
  el.style.removeProperty('outline')
  if (!el.getAttribute('style')) el.removeAttribute('style')
  getSelection().removeAllRanges()
  el.blur()
  if (el.hasAttribute('data-sticky') && !el.textContent.trim()) el.remove()
  if (before && !same(before, shot())) {
    undo.push(before)
    redo = []
    settle()
  }
  before = null
  draw()
}

const sizing = (el) => {
  const s = style(el)
  if (s.boxSizing === 'border-box') return [0, 0]
  return [number(s.paddingLeft) + number(s.paddingRight) + number(s.borderLeftWidth) + number(s.borderRightWidth),
    number(s.paddingTop) + number(s.paddingBottom) + number(s.borderTopWidth) + number(s.borderBottomWidth)]
}
const setSize = (el, width, height) => {
  const [w, h] = sizing(el)
  if (width !== null) el.style.width = `${Math.max(4, Math.round(width - w))}px`
  if (height !== null) el.style.height = `${Math.max(4, Math.round(height - h))}px`
  if (!isBoard(el) && style(el.parentElement).display.includes('flex') && !free(el)) el.style.flex = 'none'
  if (style(el).display === 'inline') el.style.display = 'inline-block'
}
const spot = (el) => {
  const b = box(el), p = box(el.offsetParent || el.parentElement), o = el.offsetParent || el.parentElement
  return [(b.x - p.x) / zoom - o.clientLeft + o.scrollLeft, (b.y - p.y) / zoom - o.clientTop + o.scrollTop]
}
const setSpot = (el, x, y) => {
  if (x !== null) {
    el.style.left = `${Math.round(x)}px`
    el.style.right = 'auto'
  }
  if (y !== null) {
    el.style.top = `${Math.round(y)}px`
    el.style.bottom = 'auto'
  }
  if (number(style(el).marginLeft) || number(style(el).marginTop)) el.style.margin = '0'
}
const loosen = (el) => {
  if (isBoard(el) || free(el)) return
  if (style(el.parentElement).position === 'static') el.parentElement.style.position = 'relative'
  el.dataset.baxWas = el.getAttribute('style') || ''
  const b = box(el), p = box(el.parentElement)
  const x = (b.x - p.x) / zoom - el.parentElement.clientLeft, y = (b.y - p.y) / zoom - el.parentElement.clientTop, width = b.width / zoom, height = b.height / zoom
  el.style.position = 'absolute'
  setSize(el, Math.ceil(width) + (hasText(el) ? 1 : 0), hasText(el) ? null : height)
  el.style.margin = '0'
  setSpot(el, x, y)
}
const fasten = (el) => {
  if (el.dataset.baxWas !== undefined) {
    el.dataset.baxWas ? el.setAttribute('style', el.dataset.baxWas) : el.removeAttribute('style')
    delete el.dataset.baxWas
    return
  }
  for (const name of ['position', 'left', 'top', 'right', 'bottom', 'margin']) el.style.removeProperty(name)
  if (free(el)) el.style.position = 'static'
}

const lines = (el) => {
  const others = [boardOf(el), el.parentElement, ...kids(el.parentElement)].filter((e, i, all) => e && !picked.includes(e) && all.indexOf(e) === i && e.isConnected)
  const x = [], y = []
  for (const o of others) {
    const b = box(o)
    x.push([b.x, b], [b.x + b.width / 2, b], [b.right, b])
    y.push([b.y, b], [b.y + b.height / 2, b], [b.bottom, b])
  }
  return { x, y }
}
const nearest = (points, targets) => {
  let best = null
  for (const p of points) for (const [t, b] of targets) {
    const d = t - p
    if (Math.abs(d) <= SNAP && (!best || Math.abs(d) < Math.abs(best.d))) best = { d, t, b }
  }
  return best
}
const guide = (axis, best, b) => {
  if (axis === 'x') {
    const from = Math.min(best.b.y, b.y), to = Math.max(best.b.bottom, b.bottom)
    guides.push({ x: best.t, y: from, width: 1, height: to - from })
  } else {
    const from = Math.min(best.b.x, b.x), to = Math.max(best.b.right, b.right)
    guides.push({ x: from, y: best.t, width: to - from, height: 1 })
  }
}

const span = (a, b) => new DOMRect(Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(a[0] - b[0]), Math.abs(a[1] - b[1]))
const setTool = (next) => {
  finish()
  tool = next
  hovered = null
  toolLook.textContent = next === 'select' ? '' : `*{cursor:${next === 'hand' ? 'grab' : next === 'text' ? 'text' : 'crosshair'}!important}`
  draw()
}
const freeze = () => boards().forEach((el) => {
  if (el.dataset.x !== undefined) return
  el.dataset.x = Math.round(places.get(el)[0])
  el.dataset.y = Math.round(places.get(el)[1])
})
const onPage = (el) => {
  if (page !== 'Page 1') el.dataset.tab = page
  return el
}
const screen = (width, height) => {
  const last = picked[0] && isBoard(boardOf(picked[0])) ? boardOf(picked[0]) : boards().at(-1), next = doc.createElement('section')
  next.setAttribute(`data-${word}`, `${deck ? 'Slide' : 'Screen'} ${every().length + 1}`)
  next.style.cssText = deck ? '' : `width:${width || last.offsetWidth}px;height:${height || (last.hasAttribute('data-page') ? 900 : last.offsetHeight)}px`
  const color = style(last).backgroundColor
  next.style.background = color === 'rgba(0, 0, 0, 0)' ? '#ffffff' : color
  return [onPage(next), last]
}
const make = (d) => {
  const kind = tool, area = span(d.at, d.now), from = [(area.x - panX) / zoom, (area.y - panY) / zoom]
  const width = area.width / zoom, height = area.height / zoom, big = d.moved && (width > 8 || height > 8)
  if (kind !== 'pen') setTool('select')
  if (kind === 'sticky') {
    edit(() => {
      const el = onPage(doc.createElement('aside'))
      el.setAttribute('data-sticky', '')
      el.style.cssText = `left:${Math.round(from[0])}px;top:${Math.round(from[1])}px${big ? `;width:${Math.round(Math.max(width, 120))}px` : ''}`
      doc.body.append(el)
      picked = [el]
    })
    return write(picked[0], false)
  }
  if (kind === 'frame') {
    if (deck) return actions.board()
    return edit(() => {
      freeze()
      const [next, last] = big ? screen(Math.round(width), Math.round(height)) : screen()
      next.dataset.x = Math.round(from[0])
      next.dataset.y = Math.round(from[1])
      last.after(next)
      picked = [next]
    })
  }
  const home = isBoard(d.board) ? d.board : null
  if (kind === 'pen') {
    if (!home || !d.moved) return
    const b = box(home), points = d.points.map((p) => [(p[0] - b.x) / zoom, (p[1] - b.y) / zoom])
    const xs = points.map((p) => p[0]), ys = points.map((p) => p[1]), x = Math.min(...xs) - 4, y = Math.min(...ys) - 4
    const w = Math.max(...xs) - x + 4, h = Math.max(...ys) - y + 4
    const path = points.map((p) => `${round(p[0] - x)} ${round(p[1] - y)}`).join('L')
    return insert(`<svg data-name="Drawing" viewBox="0 0 ${round(w)} ${round(h)}" style="width:${round(w)}px;height:${round(h)}px"><path d="M${path}" fill="none" stroke="var(--accent,#6a4fc0)" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/></svg>`, w, h, home, [x, y])
  }
  const spot = home ? [(area.x - box(home).x) / zoom, (area.y - box(home).y) / zoom] : null
  const [html, w, h] = shapes[kind]
  insert(html, w, h, home, spot)
  if (big && kind !== 'text') {
    const el = picked[0], tall = kind === 'line' && height > width
    kind === 'line' ? setSize(el, tall ? 2 : width, tall ? height : 2) : setSize(el, width, height)
    settle()
  }
  if (kind === 'text') write(picked[0])
}
const start = (event) => {
  const play = event.composedPath()[0]?.dataset?.play
  if (play) {
    event.preventDefault()
    finish()
    return post({ kind: 'play', at: every().indexOf(byId(play)) })
  }
  const section = event.composedPath()[0]?.dataset?.section
  const way = event.composedPath()[0]?.dataset?.way
  const named = event.composedPath()[0]?.dataset?.board
  if (editing) {
    if (editing.contains(event.composedPath()[0])) return
    finish()
  }
  event.preventDefault()
  window.focus()
  doc.activeElement?.blur?.()
  const at = [event.clientX, event.clientY]
  if (event.button === 1 || spaced || tool === 'hand') {
    drag = { kind: 'pan', at, from: [panX, panY] }
    return
  }
  if (event.button !== 0) return
  if (MAKERS.includes(tool)) {
    drag = { kind: 'make', at, now: at, points: [at], board: boardOf(hit(...at)) }
    return
  }
  if (tool === 'comment') {
    const el = hit(...at)
    setTool('select')
    if (!el) return
    pick([el], true)
    drag = { kind: 'none', at }
    post({ kind: 'state', state: state() })
    post({ kind: 'comment' })
    return
  }
  if (section !== undefined && groups[section] && !event.composedPath()[0].dataset.board && event.composedPath()[0].className === 'title') {
    const list = groups[section].list
    pick([], true)
    drag = { kind: deck ? 'none' : 'board', list, at, before: shot(), from: list.map((el) => places.get(el)) }
    return
  }
  if (way) {
    const el = picked[0], b = box(el)
    drag = { kind: 'size', way, el, at, before: shot(), from: b, spot: isBoard(el) ? null : spot(el), lines: lines(el), ratio: b.width / b.height }
    return
  }
  if (named) {
    const el = byId(named)
    pick([el], true)
    drag = { kind: deck ? 'none' : 'board', list: [el], at, before: shot(), from: [places.get(el)] }
    return
  }
  const el = hit(...at)
  if (!el) {
    if (!event.shiftKey) pick([], true)
    drag = { kind: 'pan', at, from: [panX, panY] }
    return
  }
  if (event.shiftKey) {
    pick(picked.includes(el) ? picked.filter((e) => e !== el) : [...picked.filter((e) => !isBoard(e)), el], true)
    drag = { kind: 'none', at }
    return
  }
  const holder = picked.find((e) => e.contains(el) && !isBoard(e))
  if (!holder) pick([el], true)
  const list = holder ? picked : [el]
  if (list.some(isBoard)) {
    drag = { kind: 'none', at, then: el }
    return
  }
  const loose = list.every(free)
  drag = { kind: loose ? 'move' : 'order', list, at, before: shot(), then: holder && holder !== el ? el : null,
    from: list.map(spot), box: box(list[0]), lines: loose ? lines(list[0]) : null }
}
const turn = (event) => {
  if (!drag) {
    if (editing || tool !== 'select' && tool !== 'comment') return
    const next = hit(event.clientX, event.clientY)
    if (next !== hovered) {
      hovered = next
      draw()
    }
    return
  }
  let dx = event.clientX - drag.at[0], dy = event.clientY - drag.at[1]
  if (!drag.moved && Math.hypot(dx, dy) < 4) return
  drag.moved = true
  guides = []
  if (drag.kind === 'pan') {
    panX = drag.from[0] + dx
    panY = drag.from[1] + dy
    move()
  } else if (drag.kind === 'make') {
    drag.now = [event.clientX, event.clientY]
    if (tool === 'pen') drag.points.push(drag.now)
    draw()
  } else if (drag.kind === 'board') {
    freeze()
    drag.list.forEach((el, i) => {
      el.dataset.x = Math.round(drag.from[i][0] + dx / zoom)
      el.dataset.y = Math.round(drag.from[i][1] + dy / zoom)
    })
    arrange()
    draw()
  } else if (drag.kind === 'move') {
    if (event.shiftKey) Math.abs(dx) > Math.abs(dy) ? dy = 0 : dx = 0
    const b = drag.box
    if (!event.metaKey) {
      const sx = nearest([b.x + dx, b.x + dx + b.width / 2, b.right + dx], drag.lines.x)
      const sy = nearest([b.y + dy, b.y + dy + b.height / 2, b.bottom + dy], drag.lines.y)
      if (sx) dx += sx.d
      if (sy) dy += sy.d
      const now = new DOMRect(b.x + dx, b.y + dy, b.width, b.height)
      if (sx) guide('x', sx, now)
      if (sy) guide('y', sy, now)
    }
    drag.list.forEach((el, i) => setSpot(el, drag.from[i][0] + dx / zoom, drag.from[i][1] + dy / zoom))
    draw()
  } else if (drag.kind === 'order') {
    let el = drag.list[0], up = el.parentElement
    const out = (e) => { const b = box(e); return event.clientX < b.x - 6 || event.clientX > b.right + 6 || event.clientY < b.y - 6 || event.clientY > b.bottom + 6 }
    while (!isBoard(up) && out(up)) {
      el.style.opacity = drag.fade || ''
      if (!el.getAttribute('style')) el.removeAttribute('style')
      drag.fade = undefined
      el = up
      up = el.parentElement
      drag.list = picked = [el]
    }
    if (drag.fade === undefined) drag.fade = el.style.opacity
    el.style.opacity = '.35'
    order(el, event.clientX, event.clientY)
    draw()
  } else if (drag.kind === 'size') {
    const { way, from, el } = drag
    let left = from.x, right = from.right, up = from.y, down = from.bottom
    if (way.includes('e')) right += dx
    if (way.includes('w')) left += dx
    if (way.includes('s')) down += dy
    if (way.includes('n')) up += dy
    if (!event.metaKey) {
      const x = nearest([way.includes('w') ? left : right], drag.lines.x), y = nearest([way.includes('n') ? up : down], drag.lines.y)
      const now = new DOMRect(left, up, right - left, down - up)
      if (x && /[ew]/.test(way)) {
        way.includes('w') ? left += x.d : right += x.d
        guide('x', x, now)
      }
      if (y && /[ns]/.test(way)) {
        way.includes('n') ? up += y.d : down += y.d
        guide('y', y, now)
      }
    }
    let width = (right - left) / zoom, height = (down - up) / zoom
    const keep = way.length === 2 && (event.shiftKey || ['IMG', 'svg'].includes(el.tagName))
    if (keep) height = width / drag.ratio
    setSize(el, /[ew]/.test(way) ? width : null, /[ns]/.test(way) ? height : null)
    if (drag.spot && free(el)) {
      if (way.includes('w')) setSpot(el, drag.spot[0] + (left - from.x) / zoom, null)
      if (way.includes('n')) setSpot(el, null, drag.spot[1] + (keep ? from.height / zoom - height : (up - from.y) / zoom))
    }
    arrange()
    draw()
  }
}
const order = (el, x, y) => {
  const parent = el.parentElement, s = style(parent), others = kids(parent).filter((k) => k !== el && !free(k))
  drop = null
  if (!others.length) return
  const across = s.display.includes('flex') ? s.flexDirection.startsWith('row') : s.display.includes('grid') ? s.gridTemplateColumns.split(' ').length > 1 : others.some((o) => style(o).display.startsWith('inline'))
  const near = others.map((o) => [o, box(o)]).sort((a, b) => Math.hypot(a[1].x + a[1].width / 2 - x, a[1].y + a[1].height / 2 - y) - Math.hypot(b[1].x + b[1].width / 2 - x, b[1].y + b[1].height / 2 - y))[0]
  const [other, b] = near
  const after = across ? x > b.x + b.width / 2 : y > b.y + b.height / 2
  const pad = 4
  drop = { parent, before: after ? other.nextElementSibling : other, rect: across
    ? { x: (after ? b.right + pad : b.x - pad) - 1.5, y: b.y, width: 3, height: b.height }
    : { x: b.x, y: (after ? b.bottom + pad : b.y - pad) - 1.5, width: b.width, height: 3 } }
}
const stop = () => {
  if (!drag) return
  const d = drag
  drag = null
  guides = []
  if (d.kind === 'make') {
    make(d)
    return draw()
  }
  if (d.kind === 'order' && d.moved) {
    const el = d.list[0]
    el.style.opacity = d.fade || ''
    if (!el.getAttribute('style')) el.removeAttribute('style')
    if (drop && drop.before !== el) drop.parent.insertBefore(el, drop.before)
  }
  drop = null
  if (!d.moved) {
    if (d.then) pick([d.then], true)
    draw()
    return
  }
  if (d.before && !same(d.before, shot())) {
    undo.push(d.before)
    redo = []
    settle()
  }
  draw()
}

const strip = (el) => {
  for (const e of [el, ...el.querySelectorAll('*')]) {
    delete e.dataset?.baxId
    delete e.dataset?.baxBoard
    e.removeAttribute('data-bax-id')
    e.removeAttribute('data-bax-board')
  }
  return el
}
const clear = (el) => ({ html: unhide(strip(el.cloneNode(true)).outerHTML) })
const actions = {
  duplicate: () => edit(() => {
    picked = picked.map((el) => {
      const copy = strip(el.cloneNode(true))
      if (isBoard(copy)) {
        copy.setAttribute(`data-${word}`, `${label(el)} copy`)
        delete copy.dataset.x
        delete copy.dataset.y
        if (el.dataset.x !== undefined) {
          copy.dataset.x = number(el.dataset.x) + el.offsetWidth + GAP
          copy.dataset.y = el.dataset.y
        }
      }
      el.after(copy)
      if (!isBoard(copy) && free(copy)) setSpot(copy, number(style(el).left) + 16, number(style(el).top) + 16)
      return copy
    })
  }),
  remove: () => edit(() => {
    const list = picked.filter((el) => !isBoard(el) || every().length > 1)
    const next = list[0] && (list[0].nextElementSibling || list[0].previousElementSibling || list[0].parentElement)
    list.forEach((el) => el.remove())
    picked = next && !skip(next) && next !== doc.body && next.isConnected ? [next] : []
  }),
  forward: () => edit(() => {
    const el = picked[0], next = el && [...el.parentElement.children].slice([...el.parentElement.children].indexOf(el) + 1).find((k) => !skip(k))
    if (next) next.after(el)
  }),
  backward: () => edit(() => {
    const el = picked[0], all = el ? [...el.parentElement.children] : [], next = all.slice(0, all.indexOf(el)).reverse().find((k) => !skip(k))
    if (next) next.before(el)
  }),
  loosen: () => edit(() => picked.forEach((el) => loosen(el))),
  fasten: () => edit(() => picked.forEach((el) => fasten(el))),
  write: () => write(picked[0]),
  parent: () => {
    const up = picked[0]?.parentElement
    if (up && up !== doc.body && boardOf(up)) pick([up], true)
  },
  child: () => {
    const el = picked[0]
    if (!el) return
    const inside = kids(el).filter((k) => !inlineIn(k))
    inside.length && !hasText(el) ? pick([inside[0]]) : write(el)
  },
  undo: () => {
    if (editing) return doc.execCommand('undo')
    const last = undo.pop()
    if (!last) return
    redo.push(shot())
    lastEdit.key = ''
    put(last)
  },
  redo: () => {
    if (editing) return doc.execCommand('redo')
    const next = redo.pop()
    if (!next) return
    undo.push(shot())
    put(next)
  },
  fit: () => fit(),
  fitPicked: () => fit(picked.length ? [boardOf(picked[0])] : null),
  actual: () => zoomAt(1),
  closer: () => zoomAt(zoom * 1.25),
  farther: () => zoomAt(zoom / 1.25),
  left: () => align('x', 0), center: () => align('x', 0.5), right: () => align('x', 1),
  top: () => align('y', 0), middle: () => align('y', 0.5), bottom: () => align('y', 1),
  spreadX: () => spread('x'), spreadY: () => spread('y'),
  board: () => edit(() => {
    const [next, last] = screen()
    if (last.dataset.section) next.dataset.section = last.dataset.section
    if (last.dataset.x !== undefined) {
      freeze()
      next.dataset.x = Math.max(...boards().map((el) => number(el.dataset.x) + el.offsetWidth)) + 80
      next.dataset.y = last.dataset.y
    }
    last.after(next)
    picked = [next]
  }),
}
const shapes = {
  text: ['<p data-name="Text" style="margin:0;font-size:24px;line-height:1.3">New text</p>', 220, 32],
  shape: ['<div data-name="Shape" style="width:180px;height:120px;border-radius:12px;background:var(--accent,#3a6fd8)"></div>', 180, 120],
  circle: ['<div data-name="Circle" style="width:120px;height:120px;border-radius:50%;background:var(--accent,#3a6fd8)"></div>', 120, 120],
  line: ['<div data-name="Line" style="width:240px;height:2px;background:currentColor"></div>', 240, 2],
}
const insert = (html, width, height, home, spot) => edit(() => {
  const near = picked[0] && boardOf(picked[0]), at = home || (isBoard(near) ? near : boards()[0]), shell = doc.createElement('div')
  shell.innerHTML = html
  const el = shell.firstElementChild
  at.append(el)
  el.style.position = 'absolute'
  const offset = (kids(at).length % 5) * 14
  el.style.left = `${Math.round(spot ? spot[0] : (at.offsetWidth - width) / 2 + offset)}px`
  el.style.top = `${Math.round(spot ? spot[1] : (at.offsetHeight - height) / 2 + offset)}px`
  picked = [el]
})
const align = (axis, part) => edit(() => {
  const list = picked.filter((el) => !isBoard(el))
  list.forEach(loosen)
  const all = list.map(box)
  if (!all.length) return
  const alone = list.length === 1, p = box(list[0].offsetParent || list[0].parentElement)
  const start = alone ? p[axis] : Math.min(...all.map((b) => b[axis]))
  const end = alone ? (axis === 'x' ? p.right : p.bottom) : Math.max(...all.map((b) => (axis === 'x' ? b.right : b.bottom)))
  list.forEach((el, i) => {
    const size = axis === 'x' ? all[i].width : all[i].height, to = start + (end - start - size) * part, by = (to - all[i][axis]) / zoom, now = spot(el)
    axis === 'x' ? setSpot(el, now[0] + by, null) : setSpot(el, null, now[1] + by)
  })
})
const spread = (axis) => edit(() => {
  const list = picked.filter((el) => !isBoard(el))
  if (list.length < 3) return
  list.forEach(loosen)
  const side = axis === 'x' ? 'width' : 'height'
  const all = list.map((el) => [el, box(el)]).sort((a, b) => a[1][axis] - b[1][axis])
  const first = all[0][1], last = all.at(-1)[1], total = all.reduce((sum, a) => sum + a[1][side], 0)
  const gap = (last[axis] + last[side] - first[axis] - total) / (all.length - 1)
  let at = first[axis]
  for (const [el, b] of all) {
    const now = spot(el), by = (at - b[axis]) / zoom
    axis === 'x' ? setSpot(el, now[0] + by, null) : setSpot(el, null, now[1] + by)
    at += b[side] + gap
  }
})

const nudge = (dx, dy) => {
  if (picked.some(isBoard)) {
    if (deck) return
    return edit(() => boards().forEach((el) => {
      const [x, y] = places.get(el), on = picked.includes(el)
      el.dataset.x = x + (on ? dx : 0)
      el.dataset.y = y + (on ? dy : 0)
    }), 'nudge')
  }
  if (!picked.every(free)) return dx < 0 || dy < 0 ? actions.backward() : actions.forward()
  edit(() => picked.forEach((el) => {
    const [x, y] = spot(el)
    setSpot(el, x + dx, y + dy)
  }), 'nudge')
}
const beside = (step) => {
  const el = picked[0]
  if (!el) return pick([boards()[0]])
  const all = isBoard(el) ? boards() : kids(el.parentElement).filter((k) => !inlineIn(k))
  pick([all[(all.indexOf(el) + step + all.length) % all.length]])
}
const key = (event) => {
  if (editing) {
    if (event.key === 'Escape' || event.key === 'Enter' && event.metaKey) {
      event.preventDefault()
      finish()
    }
    event.stopPropagation()
    return
  }
  const k = event.key.toLowerCase(), cmd = event.metaKey
  const done = (work) => {
    event.preventDefault()
    event.stopPropagation()
    work()
  }
  if (k === ' ') return done(() => { spaced = true })
  if (cmd && k === 'z') return done(event.shiftKey ? actions.redo : actions.undo)
  if (cmd && k === 'd') return done(actions.duplicate)
  if (cmd && k === '0') return done(actions.actual)
  if (cmd && (k === '=' || k === '+')) return done(actions.closer)
  if (cmd && k === '-') return done(actions.farther)
  if (cmd || event.ctrlKey) return
  if (k === '1' && event.shiftKey || k === '!') return done(actions.fit)
  if (k === 'tab') return done(() => beside(event.shiftKey ? -1 : 1))
  if (k === 'enter') return done(event.shiftKey ? actions.parent : actions.child)
  if (k === 'escape') return done(() => tool !== 'select' ? setTool('select') : picked[0] && !isBoard(picked[0]) ? actions.parent() : pick([], true))
  if (k === 'backspace' || k === 'delete') return done(actions.remove)
  if (k === 'c') return done(() => post({ kind: 'comment' }))
  const next = { v: 'select', h: 'hand', t: 'text', f: 'frame', s: 'sticky', p: 'pen', r: 'shape', o: 'circle', l: 'line' }[k]
  if (next) return done(() => setTool(next))
  const step = { arrowleft: [-1, 0], arrowright: [1, 0], arrowup: [0, -1], arrowdown: [0, 1] }[k]
  if (step && picked.length) return done(() => {
    if (event.altKey && !picked.every(free)) return step[0] + step[1] < 0 ? actions.backward() : actions.forward()
    const by = event.shiftKey ? 10 : 1
    nudge(step[0] * by, step[1] * by)
  })
}

const on = (name, work, options = true) => addEventListener(name, work, options)
on('pointerdown', start)
on('pointermove', turn)
on('pointerup', stop)
on('pointercancel', stop)
on('click', (e) => { if (!editing) e.preventDefault() })
on('dragstart', (e) => e.preventDefault())
on('contextmenu', (e) => { if (!editing) e.preventDefault() })
on('submit', (e) => e.preventDefault())
on('dblclick', (e) => {
  if (editing) return
  const named = e.composedPath()[0]?.dataset?.board
  if (named) return fit([byId(named)])
  const el = hit(e.clientX, e.clientY)
  if (el) {
    pick([el], true)
    write(el)
  }
})
on('keydown', key)
on('keyup', (e) => { if (e.key === ' ') spaced = false })
on('wheel', (e) => {
  e.preventDefault()
  if (e.ctrlKey || e.metaKey) return zoomAt(zoom * Math.exp(-e.deltaY / 150), e.clientX, e.clientY)
  panX -= e.deltaX
  panY -= e.deltaY
  move()
}, { passive: false, capture: true })
let pinch = 1
on('gesturestart', (e) => { e.preventDefault(); pinch = zoom })
on('gesturechange', (e) => { e.preventDefault(); zoomAt(pinch * e.scale, e.clientX, e.clientY) })
on('gestureend', (e) => e.preventDefault())
on('resize', draw)
on('load', () => { arrange(); draw() }, true)

window.bax = {
  load(html, kind, keep) {
    if (html === source && keep) return true
    finish()
    source = html
    deck = kind === 'slides'
    word = deck ? 'slide' : 'screen'
    const path = picked.map((el) => {
      const out = []
      for (let e = el; e && e !== doc.body; e = e.parentElement) out.unshift([...e.parentElement.children].indexOf(e))
      return out
    })
    const next = new DOMParser().parseFromString(hide(html), 'text/html')
    for (const a of [...root.attributes]) root.removeAttribute(a.name)
    for (const a of next.documentElement.attributes) root.setAttribute(a.name, a.value)
    doc.head.innerHTML = next.head.innerHTML
    for (const a of [...doc.body.attributes]) doc.body.removeAttribute(a.name)
    for (const a of next.body.attributes) doc.body.setAttribute(a.name, a.value)
    doc.body.innerHTML = next.body.innerHTML
    look.textContent = `html{background:none!important;overflow:hidden!important;height:100%!important;-webkit-user-select:none}
body{position:absolute!important;left:0!important;top:0!important;margin:0!important;padding:0!important;width:0!important;height:0!important;min-height:0!important;max-width:none!important;overflow:visible!important;display:block!important;background:none!important;transform-origin:0 0!important}
[data-${word}]{position:absolute!important;margin:0!important;box-sizing:border-box!important;overflow:hidden;container-type:inline-size}
[data-bax-away]{display:none!important}
[data-sticky]{position:absolute!important;z-index:1;box-sizing:border-box;width:300px;min-height:96px;margin:0!important;padding:18px;border-radius:4px;background:#ffe27a;color:#3a3000;font:500 22px/1.35 -apple-system,system-ui,sans-serif;text-align:left;white-space:pre-wrap;overflow-wrap:break-word}
[data-slide]{width:1280px!important;height:720px!important}
[data-notes]{display:none!important}
[contenteditable]{-webkit-user-select:text;cursor:text}
*{animation-play-state:paused!important}`
    if (!host.isConnected) root.append(look, boardLook, toolLook, host)
    undo = keep ? undo : []
    redo = []
    picked = keep ? path.map((p) => p.reduce((el, i) => el?.children[i], doc.body)).filter((el) => el && boardOf(el)) : []
    hovered = null
    arrange()
    keep ? move() : begin()
    tellTree()
    doc.fonts.ready.then(() => { arrange(); draw() })
    return true
  },
  act(name) {
    finish()
    actions[name]?.()
    if (['board', 'duplicate'].includes(name) && picked[0]) reveal(picked[0])
  },
  tool(name) { setTool(name) },
  page(name) {
    finish()
    page = name
    picked = []
    arrange()
    begin()
    tellTree()
  },
  addPage() {
    finish()
    edit(() => {
      let count = pages.length + 1
      while (pages.includes(`Page ${count}`)) count++
      const [next] = screen()
      page = next.dataset.tab = `Page ${count}`
      every().at(-1).after(next)
      picked = [next]
    })
    begin()
  },
  renamePage(name) {
    const next = name.trim()
    if (!next || pages.includes(next)) return
    edit(() => {
      for (const el of [...every(), ...stickies()]) if (tabOf(el) === page) el.dataset.tab = next
      page = next
    })
  },
  pick(ids, show) { finish(); pick(ids.map(byId)); if (show && picked[0]) fit([boardOf(picked[0])]) },
  set(name, value) {
    edit(() => picked.forEach((el) => value === null ? el.style.removeProperty(name) : el.style.setProperty(name, value)), `${name}:${picked.map(mark)}`)
  },
  box(name, value) {
    edit(() => picked.forEach((el) => {
      if (name === 'width') setSize(el, value, null)
      else if (name === 'height') setSize(el, null, value)
      else {
        loosen(el)
        name === 'x' ? setSpot(el, value, null) : setSpot(el, null, value)
      }
    }), `${name}:${picked.map(mark)}`)
  },
  control(name, value) { edit(() => root.style.setProperty(name, value), name) },
  attribute(name, value) { edit(() => picked.forEach((el) => value ? el.setAttribute(name, value) : el.removeAttribute(name)), name) },
  rename(id, name) {
    const el = byId(id)
    if (!el || !name.trim()) return
    edit(() => {
      const old = label(el)
      el.setAttribute(isBoard(el) ? `data-${word}` : 'data-name', name.trim())
      if (isBoard(el)) doc.querySelectorAll('[data-go]').forEach((l) => { if (l.dataset.go === old) l.dataset.go = name.trim() })
    })
  },
  notes(id, text) {
    const el = byId(id)
    if (!el) return
    edit(() => {
      let notes = el.querySelector('[data-notes]')
      if (!notes) {
        notes = doc.createElement('aside')
        notes.setAttribute('data-notes', '')
        el.append(notes)
      }
      text.trim() ? notes.textContent = text : notes.remove()
    }, `notes:${id}`)
  },
  shift(id, before) {
    const el = byId(id), next = before ? byId(before) : null
    if (!el || el === next) return
    edit(() => next ? next.before(el) : boards().at(-1).after(el))
  },
  picture(name, width, height) {
    if (picked.length === 1 && picked[0].tagName === 'IMG') return edit(() => picked[0].setAttribute('src', name))
    const scale = Math.min(1, 420 / Math.max(width, 1))
    insert(`<img data-name="Picture" alt="" src="${name}" style="width:${Math.round(width * scale)}px;height:${Math.round(height * scale)}px;object-fit:cover">`, width * scale, height * scale)
  },
  about(id) {
    const el = byId(id)
    if (!el) return null
    const html = clear(el).html
    return { name: label(el), board: label(boardOf(el)), html: html.length > 700 ? html.slice(0, 700) + '…' : html }
  },
  pins(list) { pins = list; draw() },
  source: () => { finish(); return pack() },
  settle() {
    if (!dirty) return null
    clearTimeout(dirty)
    dirty = 0
    return pack()
  },
}
post({ kind: 'ready' })
return true
})()
"""#

    static let sheet = #"""
(() => {
if (window.baxSheet) return true
const doc = document, root = doc.documentElement
const deck = root.dataset.baxKind === 'slides', word = deck ? 'slide' : 'screen'
const boards = [...doc.querySelectorAll(`[data-${word}]`)]
const look = doc.createElement('style')
const GAP = 48
look.textContent = `html,body{margin:0!important;padding:0!important;background:none!important;overflow:visible!important;height:auto!important;min-height:0!important}
body{display:block!important;position:static!important}
[data-${word}]{position:absolute!important;margin:0!important;box-sizing:border-box!important;overflow:hidden;container-type:inline-size}
[data-slide]{width:1280px!important;height:720px!important}
[data-notes],[data-sticky]{display:none!important}
*,*::before,*::after{animation-duration:0s!important;animation-delay:0s!important;transition:none!important}
[data-bax-alone] *{visibility:hidden!important}
[data-bax-alone] [data-bax-shown]{visibility:visible!important}
[data-bax-alone] [data-bax-shown] *{visibility:hidden!important}
[data-bax-alone] svg[data-bax-shown] *{visibility:visible!important}
[data-bax-alone]{background:none!important}
[data-bax-base] *{visibility:hidden!important}
[data-bax-alone] [data-bax-bare]{border-color:transparent!important;background-color:transparent!important;box-shadow:none!important}`
doc.head.append(look)
const across = Math.max(...boards.map((b) => b.offsetWidth), 2400)
let x = 0, y = 0, tall = 0
const spots = boards.map((el) => {
  const width = el.offsetWidth, height = el.offsetHeight
  if (x > 0 && x + width > across) {
    x = 0
    y += tall + GAP
    tall = 0
  }
  const out = { name: el.getAttribute(`data-${word}`) || '', x, y, width, height }
  el.style.setProperty('left', `${x}px`, 'important')
  el.style.setProperty('top', `${y}px`, 'important')
  x += width + GAP
  tall = Math.max(tall, height)
  return out
})
const hex = (text) => {
  const p = text.match(/[\d.]+/g)?.map(Number) || [0, 0, 0, 0]
  return { rgb: p.slice(0, 3).map((n) => Math.round(n).toString(16).padStart(2, '0')).join(''), alpha: text.startsWith('rgb') ? p[3] ?? 1 : 1 }
}
const num = (text) => parseFloat(text) || 0
let shown = 0
const parts = (index) => {
  const board = boards[index], home = board.getBoundingClientRect(), out = []
  const place = (b) => ({ x: b.x - home.x, y: b.y - home.y, width: b.width, height: b.height })
  const runs = (el, list, about) => {
    for (const node of el.childNodes) {
      if (node.nodeType === 3) {
        let text = node.data.replace(/\s+/g, ' ')
        const s = getComputedStyle(el)
        if (s.textTransform === 'uppercase') text = text.toUpperCase()
        const last = list.at(-1)
        if (!last || last.break || last.text.endsWith(' ')) text = text.replace(/^ /, '')
        if (text) list.push({ text, size: num(s.fontSize), bold: num(s.fontWeight) >= 600, italic: s.fontStyle === 'italic', color: hex(s.color).rgb, alpha: hex(s.color).alpha * about.alpha, font: s.fontFamily.split(',')[0].trim().replace(/["']/g, ''), spacing: num(s.letterSpacing) })
      } else if (node.nodeType === 1 && getComputedStyle(node).display !== 'none') {
        if (node.tagName === 'BR') list.push({ break: true, text: '' })
        else if (node.tagName !== 'svg' && node.tagName !== 'IMG') runs(node, list, about)
      }
    }
    return list
  }
  const walk = (el, alpha) => {
    const s = getComputedStyle(el), b = el.getBoundingClientRect()
    if (s.display === 'none' || s.visibility === 'hidden') return
    alpha *= num(s.opacity)
    if (alpha < 0.01) return
    const drawn = ['IMG', 'svg', 'CANVAS', 'VIDEO'].includes(el.tagName) || s.backgroundImage !== 'none'
    const fill = hex(s.backgroundColor), line = s.borderTopStyle === 'none' ? 0 : num(s.borderTopWidth)
    const edge = ['Top', 'Right', 'Bottom', 'Left'].map((side) => s[`border${side}Style`] === 'none' ? 0 : num(s[`border${side}Width`]))
    const even = edge.every((e) => e === edge[0])
    if (b.width > 0.5 && b.height > 0.5) {
      if (el !== board && (fill.alpha > 0 || (even && line > 0)) && !drawn) {
        out.push({ kind: 'shape', ...place(b), fill: fill.rgb, fillAlpha: fill.alpha * alpha, radius: Math.min(num(s.borderTopLeftRadius) * (s.borderTopLeftRadius.includes('%') ? b.width / 100 : 1), b.width / 2, b.height / 2), line: even ? line : 0, lineColor: hex(s.borderTopColor).rgb, lineAlpha: hex(s.borderTopColor).alpha * alpha })
      }
      if (!even) edge.forEach((w, i) => {
        if (!w) return
        const c = hex(s[`border${['Top', 'Right', 'Bottom', 'Left'][i]}Color`])
        const r = [{ x: b.x, y: b.y, width: b.width, height: w }, { x: b.right - w, y: b.y, width: w, height: b.height }, { x: b.x, y: b.bottom - w, width: b.width, height: w }, { x: b.x, y: b.y, width: w, height: b.height }][i]
        out.push({ kind: 'shape', ...place(r), fill: c.rgb, fillAlpha: c.alpha * alpha, radius: 0, line: 0, lineColor: '000000', lineAlpha: 0 })
      })
      if (drawn) {
        el.dataset.baxShot = ++shown
        out.push({ kind: 'picture', ...place(b), shot: shown })
      }
    }
    if (['IMG', 'svg', 'CANVAS', 'VIDEO'].includes(el.tagName)) return
    const own = [...el.childNodes].some((n) => n.nodeType === 3 && n.data.trim())
    if (own) {
      const range = doc.createRange()
      range.selectNodeContents(el)
      const t = range.getBoundingClientRect(), list = runs(el, [], { alpha })
      const height = s.lineHeight === 'normal' ? num(s.fontSize) * 1.2 : num(s.lineHeight)
      const rows = Math.max(1, Math.round(t.height / height))
      const wide = rows > 1 ? { x: b.x + num(s.paddingLeft), width: b.width - num(s.paddingLeft) - num(s.paddingRight) } : t
      if (s.display === 'list-item' && s.listStyleType !== 'none') {
        const number = s.listStyleType === 'decimal' ? `${[...el.parentElement.children].indexOf(el) + 1}.` : '•'
        const size = num(s.fontSize)
        out.push({ kind: 'text', ...place({ x: t.x - size * 1.5, y: t.y, width: size * 1.2, height }), align: 'left', rows: 1, line: height / size, runs: [{ ...list.find((r) => !r.break), text: number }] })
      }
      out.push({ kind: 'text', ...place({ x: wide.x, y: t.y, width: wide.width, height: t.height }), align: s.textAlign, rows, line: height / num(s.fontSize), runs: list })
      for (const k of el.querySelectorAll('svg, img')) walk(k, alpha)
      return
    }
    for (const k of el.children) walk(k, alpha)
  }
  walk(board, 1)
  const s = getComputedStyle(board), base = s.backgroundImage === 'none' ? hex(s.backgroundColor) : { rgb: 'ffffff', alpha: 1 }
  return { name: spots[index].name, width: home.width, height: home.height, background: base.alpha ? base.rgb : 'ffffff', notes: board.querySelector('[data-notes]')?.textContent.trim() || '', parts: out }
}
window.baxSheet = {
  spots,
  parts,
  alone(shot) {
    doc.querySelectorAll('[data-bax-alone],[data-bax-shown],[data-bax-base]').forEach((e) => ['alone', 'shown', 'base'].forEach((n) => e.removeAttribute(`data-bax-${n}`)))
    if (!shot) return null
    const el = doc.querySelector(`[data-bax-shot="${shot}"]`), board = el.closest(`[data-${word}]`)
    if (board === el) {
      el.setAttribute('data-bax-base', '')
      return JSON.stringify(spots[boards.indexOf(board)])
    }
    el.setAttribute('data-bax-shown', '')
    board.setAttribute('data-bax-alone', '')
    const b = el.getBoundingClientRect()
    return JSON.stringify({ name: '', x: b.x + scrollX, y: b.y + scrollY, width: b.width, height: b.height })
  },
}
return true
})()
"""#
}
