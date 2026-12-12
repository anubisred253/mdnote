<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { api, errorMessage, type User } from './api'
import LoginPanel from './LoginPanel.vue'
import Workspace from './Workspace.vue'
import './style.css'

const user = ref<User | null>(null)
const version = ref('')
const loading = ref(true)
const sessionError = ref('')
const reauth = ref(false)

function route(path: string) {
  if (location.pathname !== path) history.replaceState(null, '', path)
}

async function start() {
  loading.value = true
  sessionError.value = ''
  try {
    const session = await api.session()
    user.value = session.user
    version.value = session.version
    route(user.value ? '/' : '/login')
  } catch (error) {
    sessionError.value = errorMessage(error)
  } finally {
    loading.value = false
  }
}

function signedIn(account: User, appVersion: string) {
  user.value = account
  version.value = appVersion
  reauth.value = false
  route('/')
}

async function signedOut() {
  user.value = null
  route('/login')
  await start()
}

onMounted(start)
</script>

<template>
  <main v-if="loading || sessionError" class="session-shell">
    <div v-if="loading" class="session-card" role="status">正在连接 MDNote…</div>
    <div v-else class="session-card">
      <h1>MDNote</h1>
      <p role="alert">{{ sessionError }}</p>
      <button class="button primary" @click="start">重试</button>
    </div>
  </main>
  <template v-else>
    <LoginPanel v-if="!user" @signed-in="signedIn" />
    <Workspace v-else :user="user" :version="version" :inert="reauth" @signed-out="signedOut" @session-expired="reauth = true" />
    <LoginPanel v-if="reauth" overlay @signed-in="signedIn" />
  </template>
</template>
