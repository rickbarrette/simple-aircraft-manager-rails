import { Controller } from "@hotwired/stimulus"
import { t } from "i18n"

// Bulk upload of engine monitor recordings (often hundreds of files). Each is
// read here first: ones uploaded before and ones where the engine never ran
// are left out, and the rest are compressed (to about a twentieth) and sent a
// few at a time. The server checks everything again.
const AT_ONCE = 3
const TRIES = 3
const RUNNING_RPM = 300

export default class extends Controller {
  static targets = [ "input", "folder", "folderField", "progress", "bar", "status", "errors", "submit", "review" ]
  static values = { known: Array, maxBytes: Number }

  connect() {
    this.files = []
    if ("webkitdirectory" in this.folderTarget) this.folderFieldTarget.hidden = false
    this.beforeUnload = (event) => { if (this.busy) event.preventDefault() }
    window.addEventListener("beforeunload", this.beforeUnload)
  }

  disconnect() {
    this.gone = true
    window.removeEventListener("beforeunload", this.beforeUnload)
  }

  pick(event) {
    this.files = Array.from(event.target.files).filter((file) => /\.csv(\.gz)?$/i.test(file.name))
    this.progressTarget.hidden = false
    this.reviewTarget.hidden = true
    this.statusTarget.textContent = t("engine_upload.picked", { count: this.files.length })
  }

  async submit(event) {
    event.preventDefault()
    if (this.busy) return
    this.progressTarget.hidden = false
    this.errorsTarget.replaceChildren()
    if (!this.files.length) return void (this.statusTarget.textContent = t("engine_upload.choose_files"))

    this.busy = true
    this.submitTarget.disabled = true
    this.known = new Set(this.knownValue)
    this.counts = { added: 0, duplicate: 0, not_run: 0, error: 0 }
    const queue = [ ...this.files ]
    const total = queue.length
    let done = 0
    const worker = async () => {
      for (let file = queue.shift(); file && !this.gone; file = queue.shift()) {
        try {
          this.counts[await this.send(file)]++
        } catch (error) {
          this.counts.error++
          this.problem(error.message || file.name)
        }
        done++
        this.barTarget.style.width = `${Math.round((done / total) * 100)}%`
        this.statusTarget.textContent = this.summary(t("engine_upload.progress", { done, total }))
      }
    }
    await Promise.all(Array.from({ length: AT_ONCE }, worker))
    this.busy = false
    if (this.gone) return
    this.submitTarget.disabled = false
    if (!this.counts.added) return void (this.statusTarget.textContent = this.summary(t("engine_upload.nothing_new")))
    if (!this.counts.error) return window.Turbo.visit(this.upload.review_url)
    this.statusTarget.textContent = this.summary(t("engine_upload.finished_with_errors"))
    this.reviewTarget.href = this.upload.review_url
    this.reviewTarget.hidden = false
  }

  // → "added", "duplicate" or "not_run"; throws with a message to show.
  async send(file) {
    if (file.size > 200 * 1048576) throw new Error(t("engine_upload.too_large", { name: file.name }))
    const bytes = await file.arrayBuffer()
    const packed = /\.gz$/i.test(file.name)
    if (!packed) {
      const digest = await sha256(bytes)
      if (digest && this.known.has(digest)) return "duplicate"
      if (digest) this.known.add(digest)
      if (!engineRan(new TextDecoder("latin1").decode(bytes))) return "not_run"
    }
    const body = new FormData()
    const blob = packed ? file : await gzip(bytes)
    if (blob.size > this.maxBytesValue) throw new Error(t("engine_upload.too_large", { name: file.name }))
    body.append("file", blob, blob.packed || packed ? file.name.replace(/(\.gz)?$/i, ".gz") : file.name)
    const { files_url } = await this.start()
    const result = await this.post(files_url, body, file.name)
    return result.status
  }

  // Creates the upload when the first file is ready to go.
  start() {
    this.starting ||= this.post(this.element.action, new FormData(), "").then((upload) => (this.upload = upload))
    this.starting.catch(() => { this.starting = null })
    return this.starting
  }

  async post(url, body, name) {
    for (let attempt = 1; ; attempt++) {
      let response
      try {
        response = await fetch(url, {
          method: "POST", body, credentials: "same-origin",
          headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content || "" }
        })
      } catch {
        response = null // no connection
      }
      if (response && response.status < 500) {
        const data = await response.json().catch(() => ({}))
        if (response.ok) return data
        throw new Error(data.message || t("engine_upload.failed", { name }))
      }
      if (attempt === TRIES) throw new Error(t("engine_upload.failed", { name }))
      await new Promise((resolve) => setTimeout(resolve, 1000 * attempt))
    }
  }

  summary(text) {
    const { added, duplicate, not_run } = this.counts
    return [ text, t("engine_upload.added", { n: added }), duplicate && t("engine_upload.duplicates", { n: duplicate }), not_run && t("engine_upload.not_run", { n: not_run }) ]
      .filter(Boolean).join(" · ")
  }

  problem(message) {
    const item = document.createElement("li")
    item.textContent = message
    this.errorsTarget.append(item)
  }
}

// Only on https (or localhost); the server checks for duplicates either way.
async function sha256(bytes) {
  if (!window.crypto?.subtle) return null
  const digest = await crypto.subtle.digest("SHA-256", bytes)
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("")
}

async function gzip(bytes) {
  if (!window.CompressionStream) return new Blob([ bytes ])
  const stream = new Blob([ bytes ]).stream().pipeThrough(new CompressionStream("gzip"))
  const blob = await new Response(stream).blob()
  blob.packed = true
  return blob
}

// Whether the RPM column ever shows the engine running. Unsure counts as yes.
function engineRan(text) {
  const lines = text.split(/\r?\n/)
  const at = lines.findIndex((line) => line.startsWith("TIME,"))
  if (at < 0) return true
  const names = lines[at].split(",")
  const rpm = names.findIndex((name) => name.split(";")[0].trim() === "RPM")
  if (rpm < 0) return true
  let running = 0
  for (let i = at + 1; i < lines.length; i++) {
    const fields = lines[i].split(",")
    if (fields.length === names.length && Number(fields[rpm]) >= RUNNING_RPM && ++running >= 3) return true
  }
  return false
}
