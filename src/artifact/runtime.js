(() => {
  const root = document.documentElement
  const deck = root.dataset.kind === 'slides'
  const all = [...document.querySelectorAll(deck ? '[data-slide]' : '[data-screen]')]
  if (!all.length) return
  const name = (el) => (deck ? el.dataset.slide : el.dataset.screen) || ''
  const single = all.length === 1
  const linked = document.querySelector('[data-go]')
  let at = 0
  const wrap = document.createElement('div')
  wrap.id = 'bax-stage'
  all[0].before(wrap)
  all.forEach((el) => wrap.append(el))
  const fit = () => {
    const el = all[at]
    if (el.hasAttribute('data-page')) {
      el.style.transform = ''
      wrap.style.cssText = ''
      return
    }
    const width = el.offsetWidth, height = el.offsetHeight
    const both = Math.min(innerWidth / width, innerHeight / height)
    const scale = deck ? both : Math.min(1, innerWidth / width)
    el.style.transform = `scale(${scale})`
    wrap.style.width = `${width * scale}px`
    wrap.style.height = `${height * scale}px`
  }
  const nav = document.createElement('nav')
  nav.id = 'bax-nav'
  const mark = () => {
    if (deck) nav.textContent = `${at + 1} / ${all.length}`
    else [...nav.children].forEach((b, i) => b.setAttribute('aria-current', i === at))
  }
  const show = (next, remember = true) => {
    at = Math.max(0, Math.min(all.length - 1, next))
    all.forEach((el, i) => el.toggleAttribute('data-off', i !== at))
    root.toggleAttribute('data-paged', all[at].hasAttribute('data-page'))
    fit()
    mark()
    scrollTo(0, 0)
    if (remember && !single) try { history.replaceState(null, '', `#${encodeURIComponent(name(all[at]))}`) } catch {}
    window.webkit?.messageHandlers?.baxStage?.postMessage(at)
  }
  if (!deck && !single && !linked) {
    all.forEach((el, i) => {
      const button = document.createElement('button')
      button.textContent = name(el)
      button.onclick = () => show(i)
      nav.append(button)
    })
  }
  if (deck || nav.children.length) document.body.append(nav)
  document.addEventListener('click', (event) => {
    const link = event.target.closest?.('[data-go]')
    if (link) {
      const next = all.findIndex((el) => name(el) === link.dataset.go)
      if (next >= 0) {
        event.preventDefault()
        show(next)
      }
    } else if (deck && !event.target.closest('a, button, input, #bax-nav')) {
      show(at + (event.clientX < innerWidth / 4 ? -1 : 1))
    }
  })
  document.addEventListener('keydown', (event) => {
    if (!deck || event.metaKey || event.ctrlKey || event.altKey) return
    const step = { ArrowRight: 1, ArrowDown: 1, PageDown: 1, ' ': 1, Enter: 1, ArrowLeft: -1, ArrowUp: -1, PageUp: -1, Backspace: -1 }[event.key]
    if (step) show(at + step)
    else if (event.key === 'Home') show(0)
    else if (event.key === 'End') show(all.length - 1)
    else return
    event.preventDefault()
  })
  addEventListener('resize', fit)
  window.baxShow = (next) => show(next, false)
  const wanted = decodeURIComponent(location.hash.slice(1))
  show(Math.max(0, all.findIndex((el) => name(el) === wanted)), false)
  document.fonts?.ready.then(fit)
})()
