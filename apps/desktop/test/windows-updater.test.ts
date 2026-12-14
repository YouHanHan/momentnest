import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdtemp, readFile, readdir, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { WindowsUpdater } from '../src/main/windows-updater.ts'
import type { AppUpdateState } from '../src/shared/desktop-api.ts'

const version = '0.4.46'
const filename = `MomentNest-${version}-win32-x64-Setup.exe`
const url = `https://github.com/YouHanHan/momentnest/releases/download/v${version}/${filename}`
const payload = Buffer.from('demo')
const digest = (bytes: Buffer) => createHash('sha256').update(bytes).digest('hex')
const asset = { name: filename, state: 'uploaded', size: payload.length, digest: 'sha256:' + digest(payload), browser_download_url: url }
const release = { tag_name: 'v' + version, draft: false, prerelease: false, body: '界面更新', assets: [asset] }
const display = { version, size: payload.length, notes: release.body }
type Options = ConstructorParameters<typeof WindowsUpdater>[0]

/** 仅在临时目录写入合成字节，重启复用本轮缓存，网络和安装向导均由测试替代。 */
async function fixture() {
  const dataDirectory = await mkdtemp(join(tmpdir(), 'momentnest-update-'))
  const directory = join(dataDirectory, 'updates')
  const events: AppUpdateState[] = [], requests: string[] = [], verified: string[] = []
  const confirmations: string[] = [], launches: string[] = []
  const mock = {
    metadata: () => Response.json([release]),
    download: () => new Response(payload),
    confirm: async () => true,
    launch: async () => true,
  }
  const options: Options = {
    version: '0.4.45', dataDirectory, enabled: true, portable: true,
    notify: state => events.push(state),
    request: async input => {
      const address = String(input)
      requests.push(address)
      if (address.startsWith('https://api.github.com/repos/YouHanHan/momentnest/releases?')) return mock.metadata()
      assert.equal(address, url)
      return mock.download()
    },
    verify: async (name, expected) => {
      verified.push(name)
      const bytes = await readFile(join(directory, name))
      return bytes.length === expected.size && digest(bytes) === expected.sha256
    },
    confirm: async requested => { confirmations.push(requested); return mock.confirm() },
    launch: async path => { launches.push(path); return mock.launch() },
  }
  const start = () => new WindowsUpdater(options)
  return { updater: start(), start, mock, directory, options, events, requests, verified, confirmations, launches,
    cache: join(directory, 'check.json'), installer: join(directory, filename) }
}

test('同一天重启只查一次，手动检查可绕过限频，跨日和当前版本变化重新查询', async () => {
  const f = await fixture()
  f.mock.metadata = () => Response.json([])
  await f.updater.check(true)
  assert.equal(f.updater.state.phase, 'current')
  const next = f.start()
  await next.check(true)
  assert.equal(next.state.phase, 'current')
  assert.equal(f.requests.length, 1)
  f.mock.metadata = () => Response.json([release])
  await next.check()
  assert.equal(next.state.phase, 'available')
  assert.equal(f.requests.length, 2)
  const cache = JSON.parse(await readFile(f.cache, 'utf8'))
  assert.deepEqual(cache.release, display)
  await writeFile(f.cache, JSON.stringify({ ...cache, checkedAt: Date.now() - 48 * 3600 * 1000 }))
  await f.start().check(true)
  f.options.version = version
  const upgraded = f.start()
  await upgraded.check(true)
  assert.equal(upgraded.state.phase, 'current')
  assert.equal(f.requests.length, 4)
})

test('自动检查失败不会反复联网，手动重试成功；未启用更新时始终离线', async () => {
  const f = await fixture()
  f.mock.metadata = () => { throw new Error('内部网络错误') }
  await f.updater.check(true)
  assert.equal(f.updater.state.phase, 'error')
  assert.doesNotMatch(f.updater.state.message!, /内部网络错误/)
  const next = f.start()
  await next.check(true)
  assert.equal(f.requests.length, 1)
  f.mock.metadata = () => Response.json([release])
  await next.check()
  assert.deepEqual(next.state.release, display)
  f.options.enabled = false
  const disabled = f.start()
  await disabled.check(true)
  await disabled.check()
  await disabled.download()
  assert.equal(disabled.state.phase, 'error')
  assert.equal(f.requests.length, 2)
})

test('当天展示缓存不授予下载或执行权限，下载须按官方数据重新核对地址和摘要', async () => {
  const f = await fixture()
  await f.updater.check()
  const record = JSON.parse(await readFile(f.cache, 'utf8'))
  Object.assign(record.release, { url: 'https://example.com/foreign.exe', filename: 'foreign.exe', sha256: '0'.repeat(64) })
  await writeFile(f.cache, JSON.stringify(record))
  const next = f.start()
  await next.check(true)
  assert.deepEqual(next.state.release, display)
  assert.equal(f.requests.length, 1)
  await next.install()
  assert.equal(f.confirmations.length, 0)
  await next.download()
  assert.equal(next.state.phase, 'ready')
  assert.deepEqual(f.requests, [f.requests[0], f.requests[0], url])
  assert.deepEqual(await readFile(f.installer), payload)
  assert.deepEqual(f.launches, [])
  assert.ok(f.events.every(state => state.portable && !JSON.stringify(state).includes('sha256')))
})

test('已撤回或大小已变化的发行不能凭当天提示下载', async () => {
  for (const records of [[], [{ ...release, assets: [{ ...asset, size: asset.size + 1 }] }]]) {
    const f = await fixture()
    await f.updater.check()
    const next = f.start()
    await next.check(true)
    f.mock.metadata = () => Response.json(records)
    await next.download()
    assert.equal(next.state.phase, 'error')
    assert.equal(next.state.release, undefined)
    assert.deepEqual(f.requests, [f.requests[0], f.requests[0]])
    assert.deepEqual(f.verified, [])
  }
})

test('正在检查、下载或安装时不并发执行其他操作，中途取消后可重试', { timeout: 5000 }, async () => {
  const f = await fixture(), app = f.updater
  await Promise.all([app.check(), app.check(), app.download(), app.install()])
  assert.equal(f.requests.length, 1)
  let progress!: () => void
  const firstChunk = new Promise<void>(resolve => { progress = resolve })
  f.options.notify = state => {
    f.events.push(state)
    if (state.phase === 'downloading' && state.received === 2) progress()
  }
  f.mock.download = () => new Response(new ReadableStream({
    start(controller) { controller.enqueue(payload.subarray(0, 2)) },
  }))
  const pending = app.download()
  await firstChunk
  await Promise.all([app.check(), app.download(), app.install()])
  app.cancel()
  await pending
  assert.equal(app.state.phase, 'available')
  assert.equal(app.state.received, 0)
  assert.equal(f.requests.length, 2)
  assert.deepEqual(f.verified, [])
  assert.deepEqual(f.launches, [])
  f.mock.download = () => new Response(new ReadableStream({
    start(controller) {
      controller.enqueue(payload.subarray(0, 2))
      controller.enqueue(payload.subarray(2))
      controller.close()
    },
  }))
  await app.download()
  assert.equal(app.state.phase, 'ready')
  assert.equal(app.state.received, payload.length)
  assert.deepEqual(await readFile(f.installer), payload)
  assert.ok(f.events.some(state => state.phase === 'verifying'))
  await Promise.all([app.install(), app.install(), app.download(), app.check()])
  assert.deepEqual(f.confirmations, [version])
  assert.deepEqual(f.launches, [f.installer])
  assert.equal(f.requests.length, 3)
})

test('截断、超长或等长但摘要不符的字节均不得归档为安装程序，允许重新下载', async () => {
  const f = await fixture()
  await f.updater.check()
  for (const content of ['abc', 'abcde', 'abcd']) {
    f.mock.download = () => new Response(content)
    await f.updater.download()
    assert.equal(f.updater.state.phase, 'error')
    assert.equal(f.updater.state.received, 0)
    assert.deepEqual(f.updater.state.release, display)
    assert.ok(!(await readdir(f.directory)).includes(filename))
    await f.updater.install()
  }
  assert.equal(f.verified.length, 1)
  assert.match(f.verified[0], /\.part$/)
  assert.deepEqual(f.confirmations, [])
  f.mock.download = () => new Response(payload)
  await f.updater.download()
  assert.equal(f.updater.state.phase, 'ready')
  assert.deepEqual(await readFile(f.installer), payload)
})

test('取消安装保留已验文件，确认期间同长度篡改必须拦截，重新下载后可安装', async () => {
  const f = await fixture()
  await f.updater.check()
  await f.updater.download()
  f.mock.confirm = async () => false
  await f.updater.install()
  assert.equal(f.updater.state.phase, 'ready')
  assert.deepEqual(f.launches, [])
  f.mock.confirm = async () => { await writeFile(f.installer, 'fake'); return true }
  await f.updater.install()
  assert.equal(f.updater.state.phase, 'error')
  assert.deepEqual(f.launches, [])
  assert.equal(f.verified.at(-1), filename)
  f.mock.confirm = async () => true
  await f.updater.download()
  await f.updater.install()
  assert.deepEqual(f.launches, [f.installer])
  assert.deepEqual(await readFile(f.installer), payload)
})

test('复用同版安装包仍校验，服务忙或向导启动失败后允许再次确认，无需重复下载', async () => {
  const f = await fixture()
  await f.updater.check()
  await writeFile(f.installer, payload)
  await f.updater.download()
  assert.equal(f.updater.state.phase, 'ready')
  assert.deepEqual(f.verified, [filename])
  f.mock.launch = async () => false
  await f.updater.install()
  assert.equal(f.updater.state.phase, 'ready')
  assert.ok(f.updater.state.message)
  f.mock.launch = async () => { throw new Error('不公开的本机路径') }
  await f.updater.install()
  assert.equal(f.updater.state.phase, 'ready')
  assert.doesNotMatch(f.updater.state.message!, /不公开/)
  f.mock.launch = async () => true
  await f.updater.install()
  assert.deepEqual(f.confirmations, [version, version, version])
  assert.deepEqual(f.verified, [filename, filename, filename, filename])
  assert.equal(f.requests.length, 1)
  assert.equal(f.launches.length, 3)
})

test('确认期间关闭应用，迟到的确认不能启动安装程序', async () => {
  const f = await fixture()
  await f.updater.check()
  await f.updater.download()
  f.mock.confirm = async () => { f.updater.close(); return true }
  await f.updater.install()
  await f.updater.install()
  assert.deepEqual(f.confirmations, [version])
  assert.deepEqual(f.launches, [])
})
