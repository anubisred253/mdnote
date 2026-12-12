<script setup lang="ts">
import { computed, ref } from 'vue'
import DialogShell from './DialogShell.vue'

const props = defineProps<{ busy: boolean; error: string }>()
const emit = defineEmits<{ close: []; submit: [current: string, password: string, confirmation: string] }>()
const current = ref('')
const password = ref('')
const confirmation = ref('')
const mismatch = computed(() => confirmation.value !== '' && password.value !== confirmation.value)
const valid = computed(() => !!current.value &&
  [...new Intl.Segmenter().segment(password.value)].length >= 12 &&
  new TextEncoder().encode(password.value).length <= 1024 && password.value === confirmation.value)

function submit() {
  if (props.busy || !valid.value) return
  emit('submit', current.value, password.value, confirmation.value)
  current.value = ''
  password.value = ''
  confirmation.value = ''
}
</script>

<template>
  <DialogShell title="修改登录密码" @close="!busy && emit('close')">
    <form class="command-form" @submit.prevent="submit">
      <p>新密码至少 12 个字符。保存后，其他设备需要重新登录。</p>
      <label>当前登录密码
        <input v-model="current" type="password" autocomplete="current-password" :disabled="busy" required autofocus>
      </label>
      <label>新登录密码
        <input v-model="password" type="password" autocomplete="new-password" :disabled="busy" required>
      </label>
      <label>确认新登录密码
        <input v-model="confirmation" type="password" autocomplete="new-password" :disabled="busy" required>
      </label>
      <p v-if="mismatch" class="message error" role="alert">两次输入的新密码不一致。</p>
      <p v-if="error" class="message error" role="alert">{{ error }}</p>
      <div class="dialog-actions">
        <button class="button" type="button" :disabled="busy" @click="emit('close')">取消</button>
        <button class="button primary" :disabled="busy || !valid">保存新密码</button>
      </div>
    </form>
  </DialogShell>
</template>
