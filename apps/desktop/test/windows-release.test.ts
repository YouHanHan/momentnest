import assert from 'node:assert/strict'
import { test } from 'node:test'
import { findWindowsRelease, openWindowsInstaller, WindowsReleaseError } from '../src/main/windows-release.ts'
import type { WindowsRelease } from '../src/main/windows-release.ts'

const signal = new AbortController().signal
const api = 'https://api.github.com/repos/YouHanHan/momentnest/releases'
const downloads = 'https://github.com/YouHanHan/momentnest/releases/download/'
const sha256 = 'ab'.repeat(32)

/** 测试只注入合成发行列表和字节流，禁止使用外网。 */
function stable(version: string, tag = 'v' + version) {
  const name = `MomentNest-${version}-win32-x64-Setup.exe`
  const asset = { name, state: 'uploaded', size: 4, digest: 'sha256:' + sha256, browser_download_url: downloads + tag + '/' + name }
  return { tag_name: tag, draft: false, prerelease: false, body: '更新相册', assets: [asset] }
}

const release = stable('0.4.46')
const asset = release.assets[0]
const installer: WindowsRelease = {
  version: '0.4.46', size: asset.size, filename: asset.name,
  notes: release.body, url: asset.browser_download_url, sha256,
}

function find(records: unknown[], current = '0.4.45') {
  return findWindowsRelease(current, signal, async () => Response.json(records))
}

test('最新发行只有 Android 时跨页检查 Windows，按包名中的三段数字而非标签比较', async () => {
  const android = { ...stable('9.0.0'), assets: [{ name: 'MomentNest-0.4.35-build46-arm64-release.apk' }] }
  const calls: string[] = []
  const result = await findWindowsRelease('0.4.9', signal, async (url, options) => {
    calls.push(String(url))
    assert.equal(options?.redirect, 'error')
    assert.equal(options?.credentials, 'omit')
    assert.equal(new Headers(options?.headers).has('authorization'), false)
    return calls.length === 1
      ? Response.json(Array(20).fill(android), { headers: { link: '<https://example.com/>; rel="next"' } })
      : Response.json([stable('0.4.10'), release, { ...stable('9.0.1'), draft: true }, { ...stable('8.0.0'), prerelease: true }])
  })
  assert.deepEqual(calls, [api + '?per_page=20&page=1', api + '?per_page=20&page=2'])
  assert.deepEqual(result, installer)
  assert.equal((await find([stable('0.10.0', 'desktop-stable'), stable('0.9.100', 'v99.9.9')]))?.version, '0.10.0')
  assert.equal((await find([stable('1.0.0'), stable('0.999.999')]))?.version, '1.0.0')
})

test('请求页数受限，忽略同版本、低版本、便携包、其他架构和无效版本', async () => {
  let count = 0
  assert.equal(await findWindowsRelease('0.4.46', signal, async () => {
    count++
    return Response.json(Array(20).fill(release))
  }), undefined)
  assert.equal(count, 3)
  for (const name of [
    asset.name + '.zip', asset.name.replace('x64', 'arm64'), asset.name.replace('-Setup', ''),
    '../' + asset.name, 'other-' + asset.name, 'MomentNest-1.2.3-beta-win32-x64-Setup.exe',
  ]) {
    assert.equal(await find([{ ...release, assets: [{ ...asset, name }] }]), undefined)
  }
  assert.equal(await find([stable('0.4.45'), stable('0.4.44'), stable('0.4.046'), stable('2147483648.0.0')]), undefined)
  await assert.rejects(find([], '0.4.45-dev'), /当前桌面版本/)
})

test('发行说明长度受限，SHA-256 统一为小写，损坏的新包不会降级选取次新版', async () => {
  const result = await find([{ ...release, body: '文'.repeat(10000), assets: [{ ...asset, digest: 'sha256:' + sha256.toUpperCase() }] }])
  assert.equal(result?.notes.length, 6000)
  assert.equal(result?.sha256, sha256)
  for (const patch of [
    { state: 'new' }, { size: -1 }, { size: 0 }, { size: 0.5 }, { size: 1024 ** 3 + 1 }, { size: '4' },
    { digest: null }, { digest: 'sha1:' + sha256 }, { digest: 'sha256:' + sha256.slice(1) },
    { browser_download_url: asset.browser_download_url + '?token=bad' },
    { browser_download_url: asset.browser_download_url.replace('YouHanHan', 'Another') },
    { browser_download_url: asset.browser_download_url.replace('v0.4.46', 'v0.4.44') },
    { browser_download_url: asset.browser_download_url.replace('https:', 'http:') },
  ]) {
    const invalid = { ...release, assets: [{ ...asset, ...patch }] }
    await assert.rejects(find([stable('0.4.25'), invalid], '0.4.20'), WindowsReleaseError)
  }
  await assert.rejects(find([stable('0.4.46', '../..')]), WindowsReleaseError)
  assert.deepEqual(await find([{ ...stable('0.4.30'), assets: [{ ...stable('0.4.30').assets[0], digest: null }] }, release], '0.4.20'), installer)
})

test('拒绝异常、非完整或超限响应，网络错误不向界面暴露私有信息', async () => {
  for (const response of [
    Response.json({}), new Response('invalid json'), Response.json([null]), Response.json([{ ...release, assets: {} }]),
    new Response(null, { status: 302, headers: { location: 'https://example.com' } }), new Response('[]', { status: 206 }),
    new Response('[]', { headers: { 'content-length': String(2 * 1024 ** 2 + 1) } }),
    new Response(' '.repeat(2 * 1024 ** 2) + '[]'),
  ]) {
    await assert.rejects(findWindowsRelease('0.4.45', signal, async () => response), WindowsReleaseError)
  }
  await assert.rejects(findWindowsRelease('0.4.45', signal, async () => new Response(null, { status: 429 })), /限流/)
  await assert.rejects(findWindowsRelease('0.4.45', signal, async () => { throw new Error('https://example.com?token=secret') }),
    error => error instanceof WindowsReleaseError && !error.message.includes('secret'))
  await assert.rejects(findWindowsRelease('0.4.45', AbortSignal.abort(), async () => assert.fail()), /取消/)
})

test('下载仅跟随 GitHub 官方 HTTPS 资源域，保留签名查询参数并交回完整字节流', async () => {
  const destination = 'https://release-assets.githubusercontent.com/release/file?signature=example'
  const calls: string[] = []
  const result = await openWindowsInstaller(installer, signal, async (url, options) => {
    calls.push(String(url))
    assert.equal(options?.redirect, 'manual')
    assert.equal(options?.credentials, 'omit')
    assert.equal(options?.signal, signal)
    return calls.length === 1 ? Response.redirect(destination, 302) : new Response('data', { headers: { 'content-length': '4' } })
  })
  assert.deepEqual(calls, [installer.url, destination])
  assert.equal(await result.text(), 'data')
  const chunked = await openWindowsInstaller(installer, signal, async () => new Response('data'))
  assert.equal(await chunked.text(), 'data')
})

test('下载开始前再次检查缓存信息，拒绝跨仓库、明文、异常端口或凭据跳转', async () => {
  for (const patch of [{ url: 'https://example.com' }, { filename: '../payload.exe' }, { version: '1.0.0' }, { size: 0 }, { sha256: '' }]) {
    await assert.rejects(openWindowsInstaller({ ...installer, ...patch }, signal, async () => assert.fail()), /安装包/)
  }
  for (const url of [
    'https://github.com/another/project/releases/download/test/setup.exe',
    'https://fake.objects.githubusercontent.com/a', 'https://objects.githubusercontent.com.example.com/a',
    'http://objects.githubusercontent.com/a', 'https://objects.githubusercontent.com:8443/a',
    'https://user@objects.githubusercontent.com/a', 'https://objects.githubusercontent.com/a#fragment', 'http://127.0.0.1/',
  ]) {
    let count = 0
    await assert.rejects(openWindowsInstaller(installer, signal, async () => { count++; return Response.redirect(url, 307) }), /不受信任/)
    assert.equal(count, 1)
  }
})

test('跳转有上限，拒绝分段、错误长度、压缩响应及已取消的下载', async () => {
  let calls = 0
  await assert.rejects(openWindowsInstaller(installer, signal, async () => {
    calls++
    return Response.redirect('https://objects.githubusercontent.com/file', 308)
  }), /次数过多/)
  assert.equal(calls, 6)
  for (const response of [
    new Response(null, { status: 302 }), new Response('part', { status: 206 }), new Response('part', { headers: { 'content-range': 'bytes 0-3/10' } }),
    new Response('data', { headers: { 'content-length': '10' } }), new Response('data', { headers: { 'content-encoding': 'gzip' } }),
  ]) {
    await assert.rejects(openWindowsInstaller(installer, signal, async () => response), WindowsReleaseError)
  }
  await assert.rejects(openWindowsInstaller(installer, AbortSignal.abort(), async () => assert.fail()), /取消/)
})
