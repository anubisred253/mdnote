<script setup lang="ts">
import DialogShell from './DialogShell.vue'
import { preferences, resetPreferences } from './preferences'

const emit = defineEmits<{ close: []; changePassword: [] }>()
</script>

<template>
  <DialogShell title="界面设置" @close="emit('close')">
    <div class="command-form">
      <label>主题
        <select v-model="preferences.theme" autofocus>
          <option value="light">浅色</option>
          <option value="dark">深色</option>
          <option value="system">跟随系统</option>
        </select>
      </label>
      <label>正文字体
        <select v-model="preferences.font">
          <option value="default">系统默认</option>
          <option value="serif">衬线</option>
          <option value="mono">等宽</option>
        </select>
      </label>
      <label>正文字号
        <select v-model.number="preferences.size">
          <option v-for="size in [12, 14, 15, 16, 18, 20, 22, 24]" :key="size" :value="size">{{ size }} px</option>
        </select>
      </label>
      <label>正文宽度
        <select v-model="preferences.width">
          <option value="full">填满编辑区</option>
          <option value="reading">阅读宽度</option>
        </select>
      </label>
      <div>
        <button class="button" type="button" @click="emit('changePassword')">修改登录密码</button>
      </div>
      <div class="dialog-actions">
        <button class="button quiet" type="button" @click="resetPreferences">恢复默认</button>
        <button class="button primary" type="button" @click="emit('close')">完成</button>
      </div>
    </div>
  </DialogShell>
</template>
