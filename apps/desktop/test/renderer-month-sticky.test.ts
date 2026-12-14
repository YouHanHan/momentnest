import { after, before, test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync } from 'node:fs'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createServer } from 'vite'
import vue from '@vitejs/plugin-vue'
import { chromium } from 'playwright'
import type { Browser, Page } from 'playwright'

const executable = [process.env.MOMENTNEST_TEST_BROWSER, chromium.executablePath(), 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', 'C:/Program Files/Google/Chrome/Application/chrome.exe'].find((path): path is string => Boolean(path && existsSync(path)))
const rendererRoot = fileURLToPath(new URL('../src/renderer/', import.meta.url))
const bootstrapPath = '/__month_sticky_bootstrap.js', bootstrapId = '\0month-sticky-bootstrap'
let server: Awaited<ReturnType<typeof createServer>> | undefined, browser: Browser | undefined, base = ''

// 只挂载真实月份组件与合成媒体，测量滚动视口，不加载相册服务或个人记录。
const bootstrap = `
import {createApp,h,reactive} from 'vue';
import Gallery from '/src/components/VirtualMonthGallery.vue';
import UiProvider from '/src/components/UiProvider.vue';
import '/src/style.css';
const folded=reactive(new Set());
const groups=['2026-01','2025-11','2025-10'].map((key,month)=>({key,label:key.replace('-','年')+'月',assets:Array.from({length:160},(_,index)=>({id:key+'-'+index,hash:String(month*160+index).padStart(64,'0'),size:1024,filename:key+'-'+index+'.jpg',kind:'photo',date:key+'-10',dateSource:'capture',dateConfirmed:true,captureDate:key+'-10',creationDate:key+'-10',width:320,height:240,duration:0,available:true,locations:[],babyIds:[],personIds:[],favorite:false,faces:[],faceState:'done'}))}));
createApp({render:()=>h(UiProvider,null,{default:()=>h('div',{class:'sticky-test-shell'},[
  h('header',{class:'sticky-test-topbar'},'合成顶栏'),
  h('div',{class:'page-content',style:{padding:window.__padding+'px 28px'}},[
    h('section',{class:'family-workspace'},[
      h('div',{style:{height:'120px'}},'合成相册工具区'),
      h('div',{class:'media-date-groups'},[
        h(Gallery,{groups,collapsed:key=>folded.has(key),folding:false,thumbnails:{},selected:new Map(),selectionMode:false,status:()=>'',reference:()=>false,onToggle:key=>folded.has(key)?folded.delete(key):folded.add(key)})
      ])
    ])
  ])
])})}).mount('#app');
`

before(async () => {
  if (!executable) return
  server = await createServer({ configFile: false, root: rendererRoot, cacheDir: resolve(rendererRoot, '../../../..', '.cache/month-sticky-test-vite'), plugins: [vue(), {
    name: 'month-sticky-test-bootstrap',
    resolveId(id) { if (id === bootstrapPath) return bootstrapId },
    load(id) { if (id === bootstrapId) return bootstrap },
    configureServer(instance) {
      instance.middlewares.use((request, response, next) => {
        if (request.url !== '/__month_sticky_test') { next(); return }
        response.setHeader('content-type', 'text/html; charset=utf-8')
        response.end(`<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><style>html,body,#app{margin:0;height:100%;overflow:hidden}.sticky-test-shell{height:100%;display:flex;flex-direction:column}.sticky-test-topbar{height:64px;flex:none;position:relative;z-index:5;background:#fff}.sticky-test-shell>.page-content{min-height:0;max-width:none;overflow-y:auto}</style></head><body><div id="app"></div><script type="module" src="${bootstrapPath}"></script></body></html>`)
      })
    },
  }], server: { host: '127.0.0.1', port: 0, hmr: false, fs: { allow: [resolve(rendererRoot, '../../../..')] } }, logLevel: 'error' })
  await server.listen()
  const address = server.httpServer!.address() as { port: number }
  base = `http://127.0.0.1:${address.port}/__month_sticky_test`
  browser = await chromium.launch({ executablePath: executable, headless: true })
})

after(async () => { await browser?.close(); await server?.close() })

async function settle(page: Page): Promise<void> {
  await page.evaluate(() => new Promise<void>(done => requestAnimationFrame(() => requestAnimationFrame(() => done()))))
}

async function geometry(page: Page, month: number) {
  return page.evaluate(index => {
    const scroll = document.querySelector<HTMLElement>('.page-content')!
    const heading = document.querySelectorAll<HTMLElement>('.month-group-toggle')[index]!
    const bounds = heading.getBoundingClientRect()
    const port = scroll.getBoundingClientRect()
    const ancestors: { name: string; overflow: string }[] = []
    for (let node = heading.parentElement; node; node = node.parentElement) {
      ancestors.push({ name: node.className, overflow: getComputedStyle(node).overflowY })
      if (node === scroll) break
    }
    return {
      portTop: port.top + scroll.clientTop, headingTop: bounds.top, headingBottom: bounds.bottom,
      topbarBottom: document.querySelector('.sticky-test-topbar')!.getBoundingClientRect().bottom,
      stickyTop: getComputedStyle(heading).top, padding: getComputedStyle(scroll).paddingTop,
      headingParent: heading.parentElement!.tagName, parentClass: heading.parentElement!.className,
      scrollAncestor: heading.closest('.page-content') === scroll,
      ancestors,
      hitHeading: document.elementFromPoint(bounds.left + bounds.width / 2, port.top + 18)?.closest('.month-group-toggle') === heading,
      renderedCards: document.querySelectorAll('.media-card').length,
    }
  }, month)
}

for (const padding of [36, 14]) {
  test(`${padding}px 顶部留白下月份标题吸顶、交替且保留折叠与虚拟化`, { skip: !executable, timeout: 45000 }, async context => {
    const page = await browser!.newPage({ viewport: { width: 1100, height: 760 } })
    const errors: string[] = []
    page.on('pageerror', error => errors.push(error.message))
    try {
      await page.addInitScript(value => { (window as any).__padding = value }, padding)
      await page.goto(base)
      await page.locator('.media-card').first().waitFor()
      await settle(page)
      const initial = await geometry(page, 0)
      assert.equal(initial.headingParent, 'SECTION', 'abstract UiProvider 不增加吸顶元素的限制性包装层')
      assert.equal(initial.parentClass, 'media-date-group')
      assert.equal(initial.scrollAncestor, true)
      assert.deepEqual(initial.ancestors.map(ancestor => ancestor.name), ['media-date-group', 'virtual-month-gallery', 'media-date-groups', 'family-workspace', 'page-content'])
      assert.ok(initial.ancestors.slice(0, -1).every(ancestor => ancestor.overflow === 'visible'), '生产相册祖先没有额外滚动容器截断吸顶')
      assert.ok(initial.headingTop > initial.portTop + padding, '未滚到月份时标题仍保留在正常文档流')

      await page.locator('.page-content').evaluate(element => { element.scrollTop = 1200 })
      await settle(page)
      const first = await geometry(page, 0)
      context.diagnostic(JSON.stringify({ padding, first }))
      assert.ok(Math.abs(first.headingTop - first.portTop) <= 1, '当前月份必须贴住滚动视口顶边')
      assert.ok(first.headingTop >= first.topbarBottom - 1, '月份标题不应覆盖外部顶栏')
      assert.equal(first.hitHeading, true, '标题确实位于滚动视口可点击区域')
      assert.ok(first.renderedCards > 0 && first.renderedCards < 80, '滚动仍只创建视口与缓冲行')

      await page.evaluate(() => {
        const scroll = document.querySelector<HTMLElement>('.page-content')!
        const second = document.querySelectorAll<HTMLElement>('.media-date-group')[1]!
        scroll.scrollTop += second.getBoundingClientRect().top - scroll.getBoundingClientRect().top + 24
      })
      await settle(page)
      const second = await geometry(page, 1), previous = await geometry(page, 0)
      assert.ok(Math.abs(second.headingTop - second.portTop) <= 1, '下一月份到达时自然接替吸顶')
      assert.equal(second.hitHeading, true)
      assert.ok(previous.headingBottom <= second.headingTop + 1, '上一个月份标题退出，不重叠遮挡')
      assert.ok(second.renderedCards > 0 && second.renderedCards < 80, '切月后卡片数量继续有界')

      const toggle = page.locator('.month-group-toggle').nth(1)
      await toggle.click()
      await settle(page)
      assert.equal(await toggle.getAttribute('aria-expanded'), 'false')
      assert.equal(await page.locator('[data-month-grid="2025-11"]').isVisible(), false)
      await toggle.click()
      await settle(page)
      assert.equal(await toggle.getAttribute('aria-expanded'), 'true')
      assert.equal(await page.locator('[data-month-grid="2025-11"]').isVisible(), true)
      assert.ok(await page.locator('.media-card').count() < 80)
      assert.deepEqual(errors, [])
    } finally { await page.close() }
  })
}
