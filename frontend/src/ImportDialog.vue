<script setup lang="ts">
import { computed, ref, shallowRef } from 'vue'
import DialogShell from './DialogShell.vue'

const props = defineProps<{ choices: { value: string; label: string }[]; current?: string }>()
const emit = defineEmits<{
  close: []
  submit: [files: File[], paths: string[], name: string, parent: string]
}>()
const files = shallowRef<File[]>([])
const name = ref('')
const parent = ref(props.current ?? '')
const hasMarkdown = computed(() => files.value.some(file => /\.md$/i.test(file.name)))

function choose(event: Event) {
  const input = event.target as HTMLInputElement
  files.value = Array.from(input.files ?? [])
  const first = files.value[0]
  if (!name.value && first) name.value = first.webkitRelativePath.split('/')[0] || first.name.replace(/\.md$/i, '')
  input.value = ''
}

function submit() {
  if (!hasMarkdown.value || !name.value.trim()) return
  const paths = files.value.map(file =>
    file.webkitRelativePath ? file.webkitRelativePath.split('/').slice(1).join('/') : file.name)
  emit('submit', files.value, paths, name.value.trim(), parent.value)
}
</script>

<template>
  <DialogShell title="导入 Markdown" @close="emit('close')">
    <form class="command-form" @submit.prevent="submit">
      <label>选择 Markdown 文件
        <input type="file" accept=".md,text/markdown" multiple @change="choose">
      </label>
      <label>选择目录
        <input type="file" webkitdirectory multiple @change="choose">
      </label>
      <p v-if="files.length" role="status">已选择 {{ files.length }} 个文件。<span v-if="!hasMarkdown">请包含 .md 文件。</span></p>
      <label>新笔记本名称
        <input v-model="name" required>
      </label>
      <label>导入到
        <select v-model="parent">
          <option value="">根目录</option>
          <option v-for="choice in choices" :key="choice.value" :value="choice.value">{{ choice.label }}</option>
        </select>
      </label>
      <div class="dialog-actions">
        <button class="button" type="button" @click="emit('close')">取消</button>
        <button class="button primary" :disabled="!hasMarkdown || !name.trim()">导入</button>
      </div>
    </form>
  </DialogShell>
</template>
