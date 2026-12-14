<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import type { AppUpdateState } from '../../../shared/desktop-api'
import { userError } from '../ui-error'

const props = defineProps<{ state: AppUpdateState }>()
const api = window.momentnest!
const waiting = ref(false), actionError = ref('')
const status = computed(() => {
  const { phase, message } = props.state
  if (message) return message
  switch (phase) {
    case 'checking': return '正在检查更新…'
    case 'current': return '已是最新版本。'
    case 'downloading': return '正在下载安装包，可切换到相册继续使用。'
    case 'verifying': return '正在校验安装包…'
    case 'ready': return '安装包已校验，确认后将退出拾光匣并打开安装向导。'
    case 'installing': return '正在准备安装…'
    case 'error': return '更新失败，请重试。'
    case 'idle': return '每天首次启动时自动检查更新，确认后才会下载。'
    case 'available': return ''
  }
})
const megabytes = (bytes: number) => (bytes / 1024 ** 2).toFixed(1)
const checkedAt = computed(() => props.state.checkedAt && new Date(props.state.checkedAt).toLocaleString('zh-CN', {
  month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false,
}))

// 主进程推送进度后立即允许取消，不必等整个下载请求返回。
watch(() => props.state, () => { waiting.value = false; actionError.value = '' })
/** 仅在当前更新阶段显示调用失败，避免过期请求干扰后续操作。 */
async function run(action: () => Promise<void>): Promise<void> {
  if (waiting.value) return
  const initial = props.state
  waiting.value = true
  actionError.value = ''
  try { await action() }
  catch (error) { if (props.state === initial) actionError.value = userError(error) }
  finally { if (props.state === initial) waiting.value = false }
}
</script>

<template>
  <section class="directory-panel app-update" aria-label="应用更新">
    <div class="section-heading">
      <h2>应用更新</h2>
      <div class="update-actions">
        <button v-if="['idle','checking','current','available','error'].includes(state.phase)" class="secondary-button" :disabled="waiting || state.phase==='checking'" @click="run(api.checkForUpdates)">检查更新</button>
        <button v-if="state.release && (state.phase==='available' || state.phase==='error')" class="primary-button" :disabled="waiting" @click="run(api.downloadUpdate)">{{state.phase==='error'?'重新下载':'下载更新'}}</button>
        <button v-if="state.phase==='downloading'" class="secondary-button" :disabled="waiting" @click="run(api.cancelUpdate)">取消下载</button>
        <button v-if="state.phase==='ready'" class="primary-button" :disabled="waiting" @click="run(api.installUpdate)">退出并安装</button>
      </div>
    </div>
    <p v-if="state.release" class="release-info"><strong>新版本 v{{state.release.version}}</strong> · {{megabytes(state.release.size)}} MB</p>
    <p v-if="actionError || status" role="status" :class="{ 'error-text': actionError || state.phase==='error' }">{{actionError || status}}</p>
    <div v-if="state.phase==='downloading' && state.release" class="download-progress">
      <progress aria-label="安装包下载进度" :value="state.received" :max="state.release.size"></progress>
      <span>{{Math.floor(state.received / state.release.size * 100)}}% · {{megabytes(state.received)}} / {{megabytes(state.release.size)}} MB</span>
    </div>
    <p v-if="state.portable && state.release">当前使用便携版。更新将打开安装向导，原便携目录会保留。</p>
    <details v-if="state.release?.notes" class="compact-help">
      <summary>更新说明</summary>
      <p class="release-notes">{{state.release.notes}}</p>
    </details>
    <small v-if="checkedAt">上次检查 {{checkedAt}}<template v-if="state.phase==='current'"> · 每天首次启动时自动检查</template></small>
  </section>
</template>

<style scoped>
.app-update .update-actions{display:flex;flex:0 1 auto;gap:8px;flex-wrap:wrap}
.app-update small,.download-progress{color:var(--theme-muted);font-size:11px;font-variant-numeric:tabular-nums}
.release-info strong{color:var(--theme-ink)}
.download-progress{display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin:10px 0}
.download-progress progress{appearance:none;flex:1 1 140px;min-width:0;margin:0}
.download-progress progress::-webkit-progress-bar{background:var(--theme-line);border-radius:4px}
.download-progress progress::-webkit-progress-value{background:var(--theme-primary);border-radius:4px}
.release-notes{white-space:pre-wrap;overflow-wrap:anywhere;max-height:25vh;overflow:auto}
</style>
