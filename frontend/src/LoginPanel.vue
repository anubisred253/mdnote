<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { api, errorMessage, type User } from './api'

const props = defineProps<{ overlay?: boolean }>()
const emit = defineEmits<{ signedIn: [user: User, version: string] }>()
const username = ref('')
const password = ref('')
const usernameInput = ref<HTMLInputElement>()
const busy = ref(false)
const failure = ref('')

async function signIn() {
  if (busy.value) return
  busy.value = true
  failure.value = ''
  try {
    if (props.overlay) await api.session()
    const { user, version } = await api.login(username.value.trim(), password.value)
    if (user) emit('signedIn', user, version)
  } catch (error) {
    failure.value = errorMessage(error)
  } finally {
    password.value = ''
    busy.value = false
  }
}

onMounted(() => usernameInput.value?.focus())
</script>

<template>
  <div class="session-shell" :class="{ 'session-overlay': overlay }"
    :role="overlay ? 'dialog' : undefined" :aria-modal="overlay || undefined" aria-labelledby="session-heading">
    <main class="session-card">
      <div class="session-brand"><span class="brand-mark" aria-hidden="true">M</span> MDNote</div>
      <h1 id="session-heading">{{ overlay ? '重新登录' : '登录笔记库' }}</h1>
      <p v-if="overlay" class="muted">会话已过期。登录后可继续编辑当前笔记。</p>
      <form class="session-form" @submit.prevent="signIn">
        <label>账户名
          <input ref="usernameInput" v-model="username" name="username" autocomplete="username"
            spellcheck="false" required :disabled="busy">
        </label>
        <label>密码
          <input v-model="password" name="password" type="password" autocomplete="current-password"
            required :disabled="busy">
        </label>
        <p v-if="failure" class="message error" role="alert">{{ failure }}</p>
        <button class="button primary" :disabled="busy">{{ busy ? '正在登录…' : '登录' }}</button>
      </form>
    </main>
  </div>
</template>
