import sharp from 'sharp'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = dirname(dirname(fileURLToPath(import.meta.url)))
const branding = join(root, 'assets', 'branding')
const androidResources = join(root, 'apps', 'mobile', 'android', 'app', 'src', 'main', 'res')

// 从纯矢量源稿栅格化，保证小尺寸与高清图标边缘同样锐利。
const fullIconSvg = await readFile(join(branding, 'momentnest-logo-sunlit-album.svg'))
const adaptiveForegroundSvg = await readFile(join(branding, 'momentnest-logo-sunlit-album-foreground.svg'))

/** 将矢量源稿渲染为指定尺寸的透明背景 PNG，可选内缩留白。 */
async function renderSvgIcon(svgBuffer, size, innerSize = size) {
  const rendered = await sharp(svgBuffer, { density: 384 })
    .resize(innerSize, innerSize, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 } })
    .png()
    .toBuffer()
  if (innerSize === size) return rendered
  return sharp({ create: { width: size, height: size, channels: 4, background: { r: 0, g: 0, b: 0, alpha: 0 } } })
    .composite([{ input: rendered, gravity: 'centre' }])
    .png()
    .toBuffer()
}

/** 将多种尺寸的 PNG 帧封装为 Windows ICO。 */
async function buildWindowsIcon() {
  const sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
  const frames = await Promise.all(sizes.map(size => renderSvgIcon(fullIconSvg, size, Math.max(14, Math.round(size * 0.92)))))
  const header = Buffer.alloc(6 + sizes.length * 16)
  header.writeUInt16LE(1, 2)
  header.writeUInt16LE(sizes.length, 4)
  let offset = header.length
  for (const [index, size] of sizes.entries()) {
    const entry = 6 + index * 16
    header[entry] = size === 256 ? 0 : size
    header[entry + 1] = header[entry]
    header.writeUInt16LE(1, entry + 4)
    header.writeUInt16LE(32, entry + 6)
    header.writeUInt32LE(frames[index].length, entry + 8)
    header.writeUInt32LE(offset, entry + 12)
    offset += frames[index].length
  }
  await writeFile(join(branding, 'momentnest.ico'), Buffer.concat([header, ...frames]))
}

await mkdir(branding, { recursive: true })
await writeFile(join(branding, 'momentnest-icon.png'), await renderSvgIcon(fullIconSvg, 1024, 1024))
await buildWindowsIcon()
for (const [density, scale] of [['mdpi', 1], ['hdpi', 1.5], ['xhdpi', 2], ['xxhdpi', 3], ['xxxhdpi', 4]]) {
  const legacyDirectory = join(androidResources, `mipmap-${density}`)
  const foregroundDirectory = join(androidResources, `drawable-${density}`)
  await mkdir(legacyDirectory, { recursive: true })
  await mkdir(foregroundDirectory, { recursive: true })
  await writeFile(
    join(legacyDirectory, 'momentnest_launcher.png'),
    await renderSvgIcon(fullIconSvg, 48 * scale, Math.round(44 * scale)),
  )
  // 前景矢量稿已按 108dp 自适应安全区预留裁切余量，直接等比输出各密度 PNG。
  await writeFile(
    join(foregroundDirectory, 'momentnest_launcher_foreground.png'),
    await renderSvgIcon(adaptiveForegroundSvg, 108 * scale, 108 * scale),
  )
}
console.log('已生成 Windows 多尺寸 ICO、PNG 和 Android 各密度启动图标。')
