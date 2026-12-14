<script setup lang="ts">
import { computed, ref } from 'vue'
import DialogShell from './DialogShell.vue'

const props = defineProps<{ mode: 'enable' | 'unlock' | 'disable'; busy: boolean; error: string }>()
const emit = defineEmits<{ close: []; submit: [password: string, confirmation: string] }>()
const password = ref('')
const confirmation = ref('')
const mismatch = computed(() => props.mode === 'enable' && confirmation.value !== '' &&
  password.value !== confirmation.value)
const valid = computed(() => password.value !== '' && (props.mode !== 'enable' ||
  ([...password.value].length >= 6 && new TextEncoder().encode(password.value).length <= 1024 &&
    password.value === confirmation.value)))
const titles = { enable: '加密笔记', unlock: '解锁笔记', disable: '取消加密' }

function submit() {
  if (props.busy || !valid.value) return
  emit('submit', password.value, confirmation.value)
  password.value = ''
  confirmation.value = ''
}
</script>

<template>
  <DialogShell :title="titles[mode]" @close="!busy && emit('close')">
    <form class="command-form" autocomplete="off" @submit.prevent="submit">
      <p v-if="mode === 'enable'">正文和附件将加密。请保存好密码，忘记后无法恢复内容。密码至少 6 个字符。</p>
      <p v-if="mode === 'disable'">请输入当前密码。取消后，正文和附件会恢复为普通文件。</p>
      <label>笔记密码
        <!-- Keep the site's saved login password out of the note password dialog. -->
        <input v-model="password" type="password" autocomplete="new-password"
          :disabled="busy" required autofocus>
      </label>
      <label v-if="mode === 'enable'">确认密码
        <input v-model="confirmation" type="password" autocomplete="new-password" :disabled="busy" required>
      </label>
      <p v-if="mismatch" class="message error" role="alert">两次输入的密码不一致。</p>
      <p v-if="error" class="message error" role="alert">{{ error }}</p>
      <div class="dialog-actions">
        <button class="button" type="button" :disabled="busy" @click="emit('close')">取消</button>
        <button class="button primary" :disabled="busy || !valid">{{ titles[mode] }}</button>
      </div>
    </form>
  </DialogShell>
</template>
