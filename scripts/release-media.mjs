import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { createReadStream } from 'node:fs'
import { cp, mkdir, readFile } from 'node:fs/promises'
import { join, resolve } from 'node:path'

const portable = 'MomentNest-0.4.41-win32-x64'
const source = 'MomentNest-media-tools-6.1.1-fd8cfa0a5d02-sources.zip'

async function verify(path, expected) {
  const hash = createHash('sha256')
  for await (const chunk of createReadStream(path)) hash.update(chunk)
  if (hash.digest('hex') !== expected) throw new Error(`发行资料 SHA-256 不匹配：${path}`)
}

/** 只复用项目已公开的媒体工具及其对应源码，校验失败时不回退到 npm 预编译程序。 */
export async function prepareReleaseMedia(directory, output) {
  const archive = resolve(directory, portable + '.zip')
  const sources = resolve(directory, source)
  await verify(archive, '2fe03d935ae3a31a66c6685aa875b0198813b764b918cc7583dbacf307034c84')
  await verify(sources, '865111155b42a4f670ee7d06b6b0de90d1e05a61441e3810085ad68bf0fad6d0')
  const tools = join(output, 'release-media')
  await mkdir(tools, { recursive: true })
  const prefix = portable + '/resources/app/node_modules/@momentnest/media-tools'
  execFileSync('tar', ['-xf', archive, '-C', tools, '--strip-components=6', prefix + '/bin/win32-x64', prefix + '/licenses'])
  const bin = join(tools, 'bin/win32-x64')
  const info = JSON.parse(await readFile(join(bin, 'build-info.json'), 'utf8'))
  const manifest = JSON.parse(execFileSync('tar', ['-xOf', sources, 'build-info.json'], { encoding: 'utf8' }))
  for (const name of ['ffmpeg.exe', 'ffprobe.exe']) {
    if (manifest.binaries[name] !== info.binaries[name]) throw new Error(`媒体工具与源码不匹配：${name}`)
    await verify(join(bin, name), manifest.binaries[name])
  }
  await cp(sources, join(output, source), { force: false, errorOnExist: true })
  return { bin, licenses: join(tools, 'licenses') }
}

/** 保留现有路径适配模块，公开包只提供核验过的 Windows x64 程序。 */
export async function installReleaseMedia(media, input) {
  const modules = join(input, 'node_modules')
  await cp(join(media.bin, 'ffmpeg.exe'), join(modules, 'ffmpeg-static/ffmpeg.exe'), { force: false, errorOnExist: true })
  await cp(join(media.bin, 'ffprobe.exe'), join(modules, 'ffprobe-static/bin/win32/x64/ffprobe.exe'), { force: false, errorOnExist: true })
  const destination = join(input, 'licenses/media-tools')
  await cp(media.licenses, destination, { recursive: true })
  await cp(join(media.bin, 'build-info.json'), join(destination, 'build-info.json'))
}
