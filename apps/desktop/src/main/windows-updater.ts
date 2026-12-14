import { randomUUID } from 'node:crypto'
import { lstat, mkdir, open, readFile, rename, unlink, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import type { AppUpdateState } from '../shared/desktop-api.ts'
import { localDate, safePath } from '../service/files.ts'
import { findWindowsRelease, openWindowsInstaller, WindowsReleaseError, type WindowsRelease } from './windows-release.ts'

interface UpdateOptions {
  version: string
  dataDirectory: string
  enabled: boolean
  portable: boolean
  notify(state: AppUpdateState): void
  verify(name: string, release: WindowsRelease): Promise<boolean>
  confirm(version: string): Promise<boolean>
  launch(path: string): Promise<boolean>
  request?: typeof fetch
}

function summary({ version, size, notes }: WindowsRelease): AppUpdateState['release'] {
  return { version, size, notes }
}

/** 主进程保管安装权限。界面只能请求当前阶段的操作，不接受外部地址、版本或可执行路径。 */
export class WindowsUpdater {
  private readonly options: UpdateOptions
  private readonly directory: string
  private view: AppUpdateState
  private release?: WindowsRelease
  private readonly lifetime = new AbortController()
  private transfer?: AbortController

  constructor(options: UpdateOptions) {
    this.options = options
    this.directory = join(options.dataDirectory, 'updates')
    this.view = { phase: 'idle', received: 0, portable: options.portable }
  }

  get state(): AppUpdateState { return this.view }

  private publish(phase: AppUpdateState['phase'], changes: Partial<AppUpdateState> = {}): void {
    if (this.lifetime.signal.aborted) return
    this.view = { ...this.view, phase, message: undefined, ...changes }
    this.options.notify(this.view)
  }

  private async path(name: string): Promise<string> {
    await mkdir(this.directory, { recursive: true })
    return safePath(this.directory, name)
  }

  /** 本机记录只恢复当天的展示状态，不能用作下载地址或校验依据。 */
  private async restoreToday(): Promise<boolean> {
    try {
      const path = await this.path('check.json')
      if ((await lstat(path)).size > 64000) return false
      const { version, checkedAt, phase, release } = JSON.parse(await readFile(path, 'utf8'))
      if (version !== this.options.version || !Number.isSafeInteger(checkedAt) || checkedAt > Date.now() ||
          localDate(new Date(checkedAt)) !== localDate()) return false
      if (phase === 'available' && typeof release?.version === 'string' && /^\d+\.\d+\.\d+$/.test(release.version) &&
          Number.isSafeInteger(release.size) && release.size > 0 && typeof release.notes === 'string') {
        this.publish('available', { checkedAt, release: summary(release) })
      } else if (phase === 'current') this.publish('current', { checkedAt })
      else this.publish('idle', { checkedAt, message: '上次自动检查未完成，可手动重试。' })
      return true
    } catch { return false }
  }

  /** 缓存写入失败不影响本次检查，原子替换可避免写入已有链接目标。 */
  private async record(checkedAt: number, phase: string, release?: WindowsRelease): Promise<void> {
    try {
      const target = await this.path('check.json')
      const temporary = await this.path(randomUUID() + '.json')
      await writeFile(temporary, JSON.stringify({ version: this.options.version, checkedAt, phase, release: release && summary(release) }), { flag: 'wx' })
      await rename(temporary, target)
    } catch { /* 下次启动可重新检查。 */ }
  }

  /** 自动检查按本地自然日限频。手动检查绕过限频，但不与下载或安装并发。 */
  async check(automatic = false): Promise<void> {
    if (this.lifetime.signal.aborted || !['idle', 'current', 'available', 'error'].includes(this.view.phase)) return
    if (!this.options.enabled) {
      if (!automatic) this.publish('error', { message: '请在 Windows x64 打包程序中检查更新。' })
      return
    }
    this.release = undefined
    this.publish('checking', { received: 0, release: undefined })
    if (automatic && await this.restoreToday()) return
    const checkedAt = Date.now()
    try {
      this.release = await findWindowsRelease(this.options.version, this.lifetime.signal, this.options.request)
      const phase = this.release ? 'available' : 'current'
      await this.record(checkedAt, phase, this.release)
      this.publish(phase, { checkedAt, release: this.release && summary(this.release) })
    } catch (error) {
      await this.record(checkedAt, 'error')
      this.publish('error', { checkedAt, message: error instanceof WindowsReleaseError ? error.message : '检查失败，请稍后重试。' })
    }
  }

  /** 流式写入本次独占的临时文件，大小超限立即中止，校验成功才生成可执行文件。 */
  private async receive(release: WindowsRelease, signal: AbortSignal): Promise<void> {
    const name = randomUUID() + '.part'
    const path = await this.path(name)
    const file = await open(path, 'wx')
    let saved = false
    try {
      const response = await openWindowsInstaller(release, signal, this.options.request)
      let received = 0, lastProgress = 0
      const reader = response.body!.getReader()
      const cancel = () => { void reader.cancel().catch(() => {}) }
      signal.addEventListener('abort', cancel, { once: true })
      try {
        while (true) {
          signal.throwIfAborted()
          const { done, value } = await reader.read()
          if (done) break
          received += value.byteLength
          if (received > release.size) throw new WindowsReleaseError('安装包超过发布大小，已停止下载。')
          await file.writeFile(value, { signal })
          if (Date.now() - lastProgress >= 150) { this.publish('downloading', { received }); lastProgress = Date.now() }
        }
      } finally {
        signal.removeEventListener('abort', cancel)
        cancel()
      }
      await file.close()
      signal.throwIfAborted()
      if (received !== release.size) throw new WindowsReleaseError('下载不完整，请重新下载。')
      this.publish('verifying', { received })
      if (!await this.options.verify(name, release)) throw new WindowsReleaseError('安装包内容或版本校验失败，请重新下载。')
      signal.throwIfAborted()
      await rename(await this.path(name), await this.path(release.filename))
      saved = true
    } finally {
      await file.close().catch(() => {})
      if (!saved) await unlink(path).catch(() => {})
    }
  }

  /** 重新打开应用后先从官方发行列表核对缓存提示，版本变化时要求用户重新选择。 */
  async download(): Promise<void> {
    const displayed = this.view.release
    if (!displayed || !['available', 'error'].includes(this.view.phase) || this.lifetime.signal.aborted) return
    const controller = this.transfer = new AbortController()
    const timeout = AbortSignal.timeout(30 * 60 * 1000)
    const signal = AbortSignal.any([controller.signal, timeout, this.lifetime.signal])
    this.publish('downloading', { received: 0 })
    try {
      const release = this.release ?? await findWindowsRelease(this.options.version, signal, this.options.request)
      signal.throwIfAborted()
      if (!release || release.version !== displayed.version || release.size !== displayed.size) {
        this.publish('error', { release: undefined, message: '发行信息已变化，请重新检查更新。' })
        return
      }
      this.release = release
      const path = await this.path(release.filename)
      const cached = await lstat(path).catch(() => undefined)
      if (!cached?.isFile() || cached.size !== release.size || !await this.options.verify(release.filename, release)) {
        signal.throwIfAborted()
        await this.receive(release, signal)
      }
      signal.throwIfAborted()
      this.publish('ready', { received: release.size, release: summary(release) })
    } catch (error) {
      if (controller.signal.aborted) this.publish('available', { received: 0, message: '下载已取消。' })
      else this.publish('error', { received: 0, message: timeout.aborted ? '下载超时，请重新下载。' :
        error instanceof WindowsReleaseError ? error.message : '下载或校验失败，请检查网络和磁盘空间后重试。' })
    } finally { this.transfer = undefined }
  }

  /** 取消只作用于本轮下载，已归档的媒体和安装包不受影响。 */
  cancel(): void {
    if (this.view.phase === 'downloading') this.transfer?.abort()
  }

  /** 确认后再次校验磁盘文件，服务忙时保留已下载的安装包供稍后重试。 */
  async install(): Promise<void> {
    const release = this.release
    if (!release || this.view.phase !== 'ready' || this.lifetime.signal.aborted) return
    this.publish('installing')
    try {
      if (!await this.options.confirm(release.version)) { this.publish('ready'); return }
      if (this.lifetime.signal.aborted) return
      if (!await this.options.verify(release.filename, release).catch(() => false)) {
        this.publish('error', { received: 0, message: '安装包已变化或无法核验，请重新下载。' })
        return
      }
      const path = await this.path(release.filename)
      if (this.lifetime.signal.aborted) return
      if (!await this.options.launch(path)) {
        this.publish('ready', { message: '请等待相册处理完成并暂停手机上传，15 秒后再试。' })
      }
    } catch { this.publish('ready', { message: '无法启动安装向导，请稍后重试。' }) }
  }

  /** 退出应用时停止网络操作，禁止迟到的响应再触发安装。 */
  close(): void { this.lifetime.abort() }
}
