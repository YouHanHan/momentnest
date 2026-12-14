import { execFile } from 'node:child_process'
import { lstat } from 'node:fs/promises'
import { join } from 'node:path'
import { hashFile, safePath } from './files.ts'

/** 用 Windows 自带的文件版本接口读取安装包资源，不运行待检查的程序。 */
function installerVersion(path: string): Promise<string> {
  const executable = join(process.env.SystemRoot ?? 'C:\\Windows', 'System32/WindowsPowerShell/v1.0/powershell.exe')
  const script = `
    $ErrorActionPreference = 'Stop'
    $path = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::ReadLine()))
    $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($path)
    if ($info.CompanyName -ceq 'MomentNest' -and $info.ProductName -ceq '拾光匣 · MomentNest' -and
        $info.FileDescription -ceq '拾光匣安装程序' -and $info.FileVersion -ceq $info.ProductVersion) {
      [Console]::Write($info.ProductVersion)
    }`
  return new Promise((resolve, reject) => {
    // 文件路径只经标准输入传入，不拼入命令或交给 Shell 解释。
    const child = execFile(executable, ['-NoProfile', '-NonInteractive', '-Command', script],
      { windowsHide: true, timeout: 15000, maxBuffer: 4096 },
      (error, stdout) => error ? reject(error) : resolve(stdout.trim()))
    child.stdin?.on('error', reject)
    child.stdin?.end(Buffer.from(path).toString('base64') + '\n')
  })
}

/** 下载完成和安装前均由工作线程复核缓存边界、文件身份、完整指纹和实际产品版本。 */
export async function verifyWindowsInstaller(directory: string, name: string, version: string, size: number, sha256: string): Promise<boolean> {
  if (!/^\d+\.\d+\.\d+$/.test(version) || (name !== `MomentNest-${version}-win32-x64-Setup.exe` && !/^[0-9a-f-]{36}\.part$/.test(name))) return false
  const path = await safePath(directory, name)
  const before = await lstat(path)
  if (!before.isFile() || before.nlink !== 1 || before.size !== size) return false
  const content = await hashFile(path)
  if (content.size !== size || content.hash !== sha256 || await installerVersion(path) !== version) return false
  const after = await lstat(await safePath(directory, name))
  return after.isFile() && after.nlink === 1 && before.ino === after.ino && before.ctimeMs === after.ctimeMs &&
    before.mtimeMs === after.mtimeMs && before.size === after.size
}
