<script setup lang="ts">
import { onMounted, onUnmounted, ref } from 'vue'
defineProps<{ title: string }>()
const emit = defineEmits<{ close: [] }>()
const dialog = ref<HTMLDialogElement>()
onMounted(() => dialog.value?.showModal())
onUnmounted(() => dialog.value?.close())
</script>

<template>
  <dialog ref="dialog" class="workspace-dialog" aria-labelledby="workspace-dialog-title" @cancel.prevent="emit('close')">
    <header class="dialog-header">
      <h2 id="workspace-dialog-title">{{ title }}</h2>
      <button class="icon-button" type="button" aria-label="关闭对话框" @click="emit('close')">×</button>
    </header>
    <slot />
  </dialog>
</template>
