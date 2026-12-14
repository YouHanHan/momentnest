const repository = 'YouHanHan/momentnest'
const releasesApi = `https://api.github.com/repos/${repository}/releases`
const downloadPrefix = `https://github.com/${repository}/releases/download/`
const assetHosts = new Set(['release-assets.githubusercontent.com', 'objects.githubusercontent.com', 'github-releases.githubusercontent.com'])
const pageSize = 20
const maxPageBytes = 2 * 1024 ** 2
const maxInstallerBytes = 1024 ** 3
const setupName = /^MomentNest-(\d+\.\d+\.\d+)-win32-x64-Setup\.exe$/
const headers = { 'User-Agent': 'MomentNest-Windows-Updater', 'Accept-Encoding': 'identity' }

export interface WindowsRelease {
  version: string
  size: number
  notes: string
  sha256: string
  url: string
  filename: string
}

/** 只有固定的中文提示可向界面返回，不传递底层请求地址和重定向参数。 */
export class WindowsReleaseError extends Error {}

function isVersion(value: string): boolean {
  return /^(0|[1-9]\d{0,9})\.(0|[1-9]\d{0,9})\.(0|[1-9]\d{0,9})$/.test(value) &&
    value.split('.').every(part => Number(part) <= 2147483647)
}

function newer(version: string, baseline: string): boolean {
  const left = version.split('.').map(Number), right = baseline.split('.').map(Number)
  for (let index = 0; index < left.length; index++) {
    if (left[index] !== right[index]) return left[index] > right[index]
  }
  return false
}

/** 下载前再次核对地址、文件名与版本，禁止从外部传入其他仓库或任意路径。 */
function validateInstaller(release: WindowsRelease, tag: string): void {
  const { version, filename, url, size, sha256 } = release
  if (!isVersion(version) || filename !== `MomentNest-${version}-win32-x64-Setup.exe` ||
      !/^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$/.test(tag) || url !== `${downloadPrefix}${tag}/${filename}` ||
      !Number.isSafeInteger(size) || size <= 0 || size > maxInstallerBytes || !/^[a-f0-9]{64}$/.test(sha256)) {
    throw new WindowsReleaseError('Windows 安装包的地址、大小或校验信息无效，请稍后重试。')
  }
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

/** 从稳定发行中按安装包版本选择，先选最高版本再校验，避免损坏的新包导致回退。 */
function selectInstaller(releases: unknown[], currentVersion: string): WindowsRelease | undefined {
  let best: WindowsRelease | undefined
  let tag = ''
  for (const release of releases) {
    if (!isObject(release) || typeof release.draft !== 'boolean' || typeof release.prerelease !== 'boolean') {
      throw new WindowsReleaseError('更新信息格式无效，请稍后重试。')
    }
    if (release.draft || release.prerelease) continue
    if (!Array.isArray(release.assets) || release.assets.length > 500) throw new WindowsReleaseError('更新附件列表无效。')
    for (const asset of release.assets) {
      if (!isObject(asset) || typeof asset.name !== 'string') continue
      const version = setupName.exec(asset.name)?.[1]
      if (!version || !isVersion(version) || !newer(version, best?.version ?? currentVersion)) continue
      tag = typeof release.tag_name === 'string' ? release.tag_name : ''
      best = {
        version, filename: asset.name,
        size: typeof asset.size === 'number' ? asset.size : 0,
        notes: typeof release.body === 'string' ? release.body.slice(0, 6000) : '',
        sha256: typeof asset.digest === 'string' ? /^sha256:([a-fA-F0-9]{64})$/.exec(asset.digest)?.[1].toLowerCase() ?? '' : '',
        url: asset.state === 'uploaded' && typeof asset.browser_download_url === 'string' ? asset.browser_download_url : '',
      }
    }
  }
  if (best) validateInstaller(best, tag)
  return best
}

function checkResponse(response: Response): void {
  if (response.status === 200 && !response.redirected && response.body && !response.headers.has('content-range')) return
  void response.body?.cancel().catch(() => {})
  if (response.status === 403 || response.status === 429) throw new WindowsReleaseError('更新服务暂时限流，请稍后重试。')
  throw new WindowsReleaseError('更新服务响应异常，请稍后重试。')
}

/** 分块限制实际响应体大小，即使没有声明长度也不会无限制读取。 */
async function readPage(response: Response): Promise<unknown[]> {
  checkResponse(response)
  const reader = response.body!.getReader()
  try {
    if (Number(response.headers.get('content-length')) > maxPageBytes) throw new WindowsReleaseError('更新信息过大。')
    const chunks: Uint8Array[] = []
    let size = 0
    while (true) {
      const { value, done } = await reader.read()
      if (done) break
      size += value.length
      if (size > maxPageBytes) throw new WindowsReleaseError('更新信息过大。')
      chunks.push(value)
    }
    const data: unknown = JSON.parse(Buffer.concat(chunks).toString('utf8'))
    if (!Array.isArray(data) || data.length > pageSize) throw new WindowsReleaseError('更新列表无效。')
    return data
  } finally { void reader.cancel().catch(() => {}) }
}

/** 最新发行可能只包含 Android 包，固定查询最近三页，不跟随服务器提供的分页地址。 */
export async function findWindowsRelease(currentVersion: string, signal: AbortSignal, request: typeof fetch = fetch): Promise<WindowsRelease | undefined> {
  if (!isVersion(currentVersion)) throw new WindowsReleaseError('无法确认当前桌面版本。')
  const deadline = AbortSignal.any([signal, AbortSignal.timeout(30000)])
  const releases: unknown[] = []
  try {
    for (let page = 1; page <= 3; page++) {
      deadline.throwIfAborted()
      const response = await request(`${releasesApi}?per_page=${pageSize}&page=${page}`, {
        signal: deadline, redirect: 'error', credentials: 'omit', headers: { ...headers, Accept: 'application/vnd.github+json' },
      })
      const records = await readPage(response)
      releases.push(...records)
      if (records.length < pageSize) break
    }
    deadline.throwIfAborted()
    return selectInstaller(releases, currentVersion)
  } catch (error) {
    if (signal.aborted) throw new WindowsReleaseError('检查更新已取消。')
    if (deadline.aborted) throw new WindowsReleaseError('检查更新超时，请稍后重试。')
    if (error instanceof WindowsReleaseError) throw error
    if (error instanceof SyntaxError) throw new WindowsReleaseError('更新信息格式无效。')
    throw new WindowsReleaseError('无法检查更新，请检查网络后重试。')
  }
}

/** 只允许官方附件跳转到 GitHub 的 HTTPS 资源域，签名查询串只用于当前请求。 */
export async function openWindowsInstaller(release: WindowsRelease, signal: AbortSignal, request: typeof fetch = fetch): Promise<Response> {
  try {
    let url = release.url
    validateInstaller(release, url.slice(downloadPrefix.length).split('/')[0])
    for (let hop = 0; hop <= 5; hop++) {
      signal.throwIfAborted()
      const response = await request(url, {
        signal, redirect: 'manual', credentials: 'omit', headers: { ...headers, Accept: 'application/octet-stream' },
      })
      if ([301, 302, 303, 307, 308].includes(response.status)) {
        void response.body?.cancel().catch(() => {})
        const location = response.headers.get('location')
        if (!location) throw new WindowsReleaseError('缺少更新下载跳转地址。')
        const next = new URL(location, url)
        if (next.protocol !== 'https:' || next.port || next.username || next.password || next.hash || !assetHosts.has(next.hostname)) {
          throw new WindowsReleaseError('更新下载跳转到不受信任的地址。')
        }
        url = next.href
        continue
      }
      checkResponse(response)
      const size = response.headers.get('content-length'), encoding = response.headers.get('content-encoding')
      if ((size !== null && size !== String(release.size)) || (encoding !== null && encoding.toLowerCase() !== 'identity')) {
        void response.body!.cancel().catch(() => {})
        throw new WindowsReleaseError('安装包大小或编码与发布信息不符，请重新检查更新。')
      }
      return response
    }
    throw new WindowsReleaseError('更新下载跳转次数过多。')
  } catch (error) {
    if (signal.aborted) throw new WindowsReleaseError('更新下载已取消或超时。')
    if (error instanceof WindowsReleaseError) throw error
    throw new WindowsReleaseError('无法下载安装包，请检查网络后重试。')
  }
}
