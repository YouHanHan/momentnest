<script setup lang="ts">
import type { MediaAsset } from '../../../shared/family'
import UiIcon from './UiIcon.vue'
import GrowthWatermarkStamp from './GrowthWatermarkStamp.vue'
import type { GrowthStamp } from '../family-ui'

defineProps<{ asset: MediaAsset; thumbnail?: string; selected: boolean; age?: string; stamp?: GrowthStamp | null; selectionMode?: boolean; candidate?: boolean; status?: string; reference?: boolean }>()
defineEmits<{ open: [asset: MediaAsset]; select: [asset: MediaAsset]; favorite: [asset: MediaAsset]; 'thumbnail-error': [asset: MediaAsset] }>()

const duration = (seconds: number) => `${String(Math.floor(seconds / 60)).padStart(2, '0')}:${String(Math.floor(seconds % 60)).padStart(2, '0')}`
const dateLabel = (asset: MediaAsset) => ({ capture: '拍摄日期', creation: '文件创建日期', manual: '手动确认日期', unknown: '日期未知' })[asset.dateSource]
</script>

<template>
  <article class="media-card" :class="{ 'is-selected': selected, 'is-missing': !asset.available, 'selection-mode': selectionMode }">
    <button class="media-cover" @click="selectionMode ? $emit('select', asset) : $emit('open', asset)" :aria-label="`查看${asset.kind === 'video' ? '视频' : '照片'} ${asset.filename}`">
      <img v-if="thumbnail" :src="thumbnail" :alt="asset.filename" loading="lazy" @error="$emit('thumbnail-error',asset)">
      <span v-else class="media-placeholder"><UiIcon :name="asset.kind === 'video' ? 'play' : 'photo'" :size="32" /></span>
      <span v-if="asset.kind === 'video'" class="media-duration"><UiIcon name="camera" :size="11" />{{ duration(asset.duration) }}</span>
      <span v-if="age" class="media-age">{{ age }}</span>
      <GrowthWatermarkStamp v-if="stamp&&thumbnail" :stamp="stamp" />
      <span v-if="status||candidate" class="media-candidate" :class="{'media-confirmed':status==='人工确认','media-automatic':status==='自动匹配','above-growth-stamp':stamp&&thumbnail}">{{status||(candidate?'待确认':'')}}</span>
      <span v-if="reference" class="media-reference">已作参考</span>
      <span v-if="!asset.available" class="media-unavailable">{{ asset.locations.some(location => location.unavailableReason === 'changed') ? '原文件已变化' : '原文件不可用' }}</span>
    </button>
    <button class="media-select" :class="{ checked: selected }" :aria-pressed="selected" :aria-label="`选择 ${asset.filename}`" @click="$emit('select', asset)"><UiIcon v-if="selected" name="check" :size="16" /></button>
    <button class="media-favorite" :class="{ checked: asset.favorite }" :aria-pressed="asset.favorite" :aria-label="`${asset.favorite ? '取消收藏' : '收藏'} ${asset.filename}`" @click="$emit('favorite', asset)"><UiIcon name="heart" :size="15" /></button>
    <div class="media-card-info"><strong :title="asset.filename">{{ asset.filename }}</strong><span>{{ asset.date ?? '日期待确认' }} · {{ dateLabel(asset) }}</span><small>{{ asset.locations.map(item => item.source === 'phone' ? '手机' : '电脑文件夹').filter((value, index, all) => all.indexOf(value) === index).join(' / ') }}</small></div>
  </article>
</template>

<style scoped>
/* 磨砂半透明状态胶囊，不以大块实心白底遮挡照片主体。 */
.media-candidate{position:absolute;left:7px;bottom:7px;padding:2px 8px;border-radius:999px;background:rgba(196,126,40,.88);color:#fff;font-size:10px;font-weight:600;line-height:1.45;letter-spacing:.01em;pointer-events:none;backdrop-filter:blur(6px);box-shadow:0 1px 4px rgba(44,34,29,.18)}
.media-age~.media-candidate{bottom:34px}
.media-confirmed{background:rgba(62,128,97,.86);color:#fff}
.media-automatic{background:rgba(44,34,29,.54);color:#fff}
.media-reference{position:absolute;left:7px;top:36px;padding:2px 7px;border-radius:999px;background:rgba(216,111,82,.9);color:#fff;font-size:9.5px;font-weight:600;line-height:1.4;pointer-events:none;backdrop-filter:blur(6px);box-shadow:0 1px 4px rgba(44,34,29,.16)}
.media-candidate.above-growth-stamp{bottom:auto;top:7px;left:36px;max-width:calc(100% - 72px);white-space:nowrap;font-size:9.5px;padding:2px 7px}
</style>
