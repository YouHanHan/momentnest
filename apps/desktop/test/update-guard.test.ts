import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createHash, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { mkdir, mkdtemp, readFile } from 'node:fs/promises'
import { Agent, request } from 'node:https'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { Worker } from 'node:worker_threads'
import { Receiver } from '../src/service/receiver.ts'
import type { UploadSession } from '../src/service/types.ts'

test('更新避开分块间隙，离线后允许暂停接收并保留原偏移和接收设置', async t => {
  const data = await mkdtemp(join(tmpdir(), 'momentnest-update-upload-'))
  const receiver = new Receiver(data)
  t.after(() => receiver.close())
  const library = join(data, 'library')
  await mkdir(library)
  const libraryId = await receiver.addDirectory(library, 'library')
  await receiver.start(0, '127.0.0.1')
  const { cert } = JSON.parse(await readFile(join(data, 'tls-identity.json'), 'utf8'))
  const agent = new Agent({ ca: cert, checkServerIdentity: (_, peer) =>
    peer.fingerprint256.replaceAll(':', '').toLowerCase() === receiver.fingerprint ? undefined : new Error('接收端证书不匹配') })
  t.after(() => agent.destroy())
  let token = ''
  const call = <T = UploadSession>(method: string, path: string, body?: unknown, status = 200): Promise<T> => new Promise((resolve, reject) => {
    const bytes = Buffer.isBuffer(body) ? body : body === undefined ? undefined : Buffer.from(JSON.stringify(body))
    const req = request({ hostname: '127.0.0.1', port: receiver.port, agent, method, path, headers: {
      ...(token ? { authorization: `Bearer ${token}` } : {}), ...(bytes ? { 'content-length': bytes.length } : {}),
    } }, res => {
      const chunks: Buffer[] = []
      res.on('data', chunk => chunks.push(chunk)).on('error', reject).on('end', () => {
        if (res.statusCode !== status) return reject(new Error(`${method} ${path} 返回 ${res.statusCode}，预期 ${status}`))
        try { resolve(JSON.parse(Buffer.concat(chunks).toString())) } catch (error) { reject(error) }
      })
    })
    req.on('error', reject).end(bytes)
  })
  const paired = await call<{ token: string }>('POST', '/v1/pair', { secret: receiver.pairInfo().secret, name: '合成手机' })
  token = paired.token
  const batch = await call<{ id: string }>('POST', '/v1/batches', { clientKey: randomUUID(), libraryId, mode: 'capture' })
  const bytes = Buffer.from('synthetic-image')
  let now = Date.now()
  t.mock.method(Date, 'now', () => now)
  const session = await call('POST', '/v1/uploads', {
    clientKey: randomUUID(), batchId: batch.id, filename: 'sample.jpg', size: bytes.length, hash: createHash('sha256').update(bytes).digest('hex'),
  })
  assert.equal(receiver.prepareForUpdate(), false)
  now += 10000
  const path = `/v1/uploads/${session.id}`
  const partial = await call('PUT', `${path}/content?offset=0`, bytes.subarray(0, 3))
  now += 10000
  assert.equal(receiver.prepareForUpdate(), false, '最近一次写入应重新计算分块保护时间')
  now += 60000
  const config = receiver.store.get('config', 'main')
  assert.equal(receiver.prepareForUpdate(), true)
  await call<unknown>('PUT', `${path}/content?offset=3`, bytes.subarray(3), 503)
  assert.deepEqual(receiver.store.get('session', session.id), partial)
  assert.deepEqual(receiver.store.get('config', 'main'), config)
  receiver.resumeAfterUpdate()
  assert.deepEqual(receiver.store.get('config', 'main'), config)
  assert.equal((await call('PUT', `${path}/content?offset=3`, bytes.subarray(3))).offset, bytes.length)
})

test('历史扫描、导入预扫描和归档期间拒绝更新，结束后保留用户手动暂停设置', async t => {
  const data = await mkdtemp(join(tmpdir(), 'momentnest-update-scan-'))
  const receiver = new Receiver(data)
  t.after(() => receiver.close())
  const root = join(data, 'source'), library = join(data, 'target')
  await Promise.all([mkdir(root), mkdir(library)])
  const rootId = await receiver.addDirectory(root, 'root')
  const libraryId = await receiver.addDirectory(library, 'library')
  receiver.setAccepting(false)
  const checkBusy = async () => {
    assert.equal(receiver.prepareForUpdate(), false)
    for (let attempt = 0; attempt < 200; attempt++) {
      await delay(10)
      if (receiver.prepareForUpdate()) {
        receiver.resumeAfterUpdate()
        assert.equal(receiver.accepting, false)
        assert.equal(receiver.store.get<{ accepting: boolean }>('config', 'main')?.accepting, false)
        return
      }
    }
    assert.fail('处理结束后仍无法准备更新')
  }
  await receiver.scan()
  await checkBusy()
  const plan = receiver.family.prepareImport(rootId, 'copy', libraryId)
  await checkBusy()
  receiver.family.executeImport(plan.id)
  await checkBusy()
})

test('接收线程通过更新预检后拒绝新任务，取消后可继续响应', async t => {
  const dataDirectory = await mkdtemp(join(tmpdir(), 'momentnest-update-worker-'))
  const worker = new Worker(new URL('../src/service/worker.ts', import.meta.url), {
    workerData: { dataDirectory, host: '127.0.0.1', port: 0 }, execArgv: ['--experimental-transform-types'],
  })
  t.after(async () => { await worker.terminate() })
  const reply = async () => (await once(worker, 'message', { signal: AbortSignal.timeout(15000) }))[0]
  assert.equal((await reply()).ready, true)
  let id = 0
  const call = async (method: string) => {
    worker.postMessage({ id: ++id, method, args: [] })
    const message = await reply()
    assert.equal(message.id, id)
    return message
  }
  assert.equal((await call('prepareForUpdate')).value, true)
  assert.match((await call('scan')).error, /安装更新/)
  assert.equal((await call('resumeAfterUpdate')).error, undefined)
  assert.equal((await call('snapshot')).value.accepting, true)
  assert.equal((await call('close')).error, undefined)
})
