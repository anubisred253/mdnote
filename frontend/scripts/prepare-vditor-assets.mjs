import { appendFile, cp, mkdir, readFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'

const source = new URL('../node_modules/vditor/dist/', import.meta.url)
const destination = new URL('../public/vditor/dist/', import.meta.url)

await mkdir(destination, { recursive: true })
for (const directory of ['css', 'images', 'js']) {
  await cp(
    fileURLToPath(new URL(directory, source)),
    fileURLToPath(new URL(directory, destination)),
    { recursive: true },
  )
}

const mermaidPolicy = await readFile(new URL('./mermaid-security.js', import.meta.url), 'utf8')
await appendFile(new URL('js/mermaid/mermaid.min.js', destination), '\n' + mermaidPolicy)
