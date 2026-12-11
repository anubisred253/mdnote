// Vditor initializes Mermaid for each render. Keep the application's policy
// in effect for that call and for configuration embedded in a diagram.
;(() => {
  const api = globalThis.mermaid
  const initialize = api.initialize.bind(api)
  const render = api.render.bind(api)
  const secure = [...new Set([
    ...api.mermaidAPI.getConfig().secure,
    'securityLevel', 'htmlLabels', 'flowchart',
  ])]

  globalThis.mermaid = {
    ...api,
    initialize(config = {}) {
      return initialize({
        ...config,
        secure,
        securityLevel: 'strict',
        htmlLabels: false,
        flowchart: { ...config.flowchart, htmlLabels: false },
      })
    },
    async render(...args) {
      const result = await render(...args)
      // Some diagram types still emit SVG anchors in strict mode.
      const output = document.createElement('template')
      output.innerHTML = result.svg
      for (const anchor of output.content.querySelectorAll('a')) {
        anchor.replaceWith(...anchor.childNodes)
      }
      for (const node of output.content.querySelectorAll('.clickable')) {
        node.classList.remove('clickable')
      }
      return { ...result, svg: output.innerHTML }
    },
  }
})()
