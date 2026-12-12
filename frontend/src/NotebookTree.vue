<script setup lang="ts">
import type { Notebook } from './api'

defineProps<{ notebooks: Notebook[]; activeId?: string; expanded: Set<string> }>()
defineEmits<{ select: [book: Notebook]; toggle: [id: string]; manage: [book: Notebook] }>()
</script>

<template>
  <ul class="notebook-tree">
    <li v-for="book in notebooks" :key="book.id">
      <div class="tree-row" :class="{ selected: activeId === book.id }" @contextmenu.prevent="$emit('manage', book)">
        <button v-if="book.children.length" class="tree-toggle icon-button" type="button"
          :aria-label="(expanded.has(book.id) ? '折叠 ' : '展开 ') + book.name"
          :aria-expanded="expanded.has(book.id)" @click="$emit('toggle', book.id)">
          <span class="chevron" :class="{ open: expanded.has(book.id) }" aria-hidden="true"></span>
        </button>
        <span v-else class="tree-spacer"></span>
        <button class="tree-label" type="button" :aria-current="activeId === book.id ? 'true' : undefined"
          :aria-label="book.name" :aria-description="book.note_count + ' 篇笔记'"
          :title="book.name + '（' + book.note_count + '）'" @click="$emit('select', book)">
          <span class="folder-mark" aria-hidden="true"></span>
          <span class="tree-title"><span class="tree-name">{{ book.name }}</span><span class="tree-count" aria-hidden="true">（{{ book.note_count }}）</span></span>
        </button>
        <button class="tree-menu icon-button" type="button" :aria-label="book.name + ' 的笔记本操作'"
          @click="$emit('manage', book)">⋯</button>
      </div>
      <NotebookTree v-if="book.children.length && expanded.has(book.id)" :notebooks="book.children"
        :active-id="activeId" :expanded="expanded" @select="$emit('select', $event)"
        @toggle="$emit('toggle', $event)" @manage="$emit('manage', $event)" />
    </li>
  </ul>
</template>
