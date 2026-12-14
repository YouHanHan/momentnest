<script setup lang="ts">
import type { GrowthStamp } from '../family-ui'

defineProps<{ stamp: GrowthStamp }>()
</script>

<template>
  <span class="growth-watermark-stamp" :aria-label="`${stamp.age}，拍摄于 ${stamp.date}`">
    <span class="growth-stamp-text"><strong>{{ stamp.age }}</strong><small>{{ stamp.date }}</small></span>
  </span>
</template>

<style scoped>
.growth-watermark-stamp{position:absolute;inset:0;container-type:size;pointer-events:none;text-align:left;color:#fffdf9;user-select:none}
.growth-watermark-stamp::before{content:"";position:absolute;left:0;right:0;bottom:0;height:44%;background:linear-gradient(to top,rgba(36,24,18,.58) 0%,rgba(36,24,18,.22) 55%,rgba(36,24,18,0) 100%);pointer-events:none}
.growth-stamp-text{position:absolute;left:6%;right:6%;bottom:6%;display:flex;flex-direction:column;gap:min(2px,1.2cqh);isolation:isolate;text-shadow:0 1px 4px rgba(24,16,12,.45)}
.growth-stamp-text strong{font-size:min(max(10px,6cqmin),20cqh);font-weight:700;line-height:1.3;letter-spacing:.01em;overflow-wrap:anywhere}
.growth-stamp-text small{font-size:min(max(8px,3.8cqmin),13cqh);font-weight:600;line-height:1.25;letter-spacing:.08em;opacity:.88}
</style>
