<script setup lang="ts">
import { onMounted, onUnmounted, ref } from 'vue'
const props = defineProps<{ title: string; dismissOnBackdrop?: boolean }>()
const emit = defineEmits<{ close: [] }>()
const dialog = ref<HTMLDialogElement>()
onMounted(() => dialog.value?.showModal())
onUnmounted(() => dialog.value?.close())

function closeFromBackdrop(event: MouseEvent) {
  if (!props.dismissOnBackdrop || !dialog.value) return
  const { left, right, top, bottom } = dialog.value.getBoundingClientRect()
  if (event.clientX < left || event.clientX >= right || event.clientY < top || event.clientY >= bottom) emit('close')
}
</script>

<template>
  <dialog ref="dialog" class="workspace-dialog" aria-labelledby="workspace-dialog-title" @cancel.prevent="emit('close')"
    @click.self="closeFromBackdrop">
    <header class="dialog-header">
      <h2 id="workspace-dialog-title">{{ title }}</h2>
      <button class="icon-button" type="button" aria-label="关闭对话框" @click="emit('close')">×</button>
    </header>
    <slot />
  </dialog>
</template>
