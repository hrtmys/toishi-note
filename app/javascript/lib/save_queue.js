const DEBOUNCE_MS = 500

// Keyed by note path, so every page instance of a note in this tab shares one queue and one version.
const noteQueues = new Map()

export function noteQueue(noteUrl, options) {
  let queue = noteQueues.get(noteUrl)
  if (!queue) {
    queue = new SaveQueue(options)
    noteQueues.set(noteUrl, queue)
  }
  return queue
}

export function findNoteQueue(noteUrl) {
  return noteQueues.get(noteUrl)
}

export function allNoteQueues() {
  return Array.from(noteQueues.values())
}

// Serializes one note's autosaves: at most one in flight, and each save
// reads the lock version only when it is sent, after the previous response
// updated it. After a 409 every save is held until keepMine() or discard().
export class SaveQueue {
  constructor({ version, send, onChange }) {
    this.version = Number(version)
    this.send = send
    this.onChange = onChange
    this.scheduled = new Map() // field -> { value, seq, waiters, timer }
    this.pending = new Map() // field -> { value, seq, waiters }
    this.inFlight = false
    this.inFlightField = null
    this.held = false
    this.lowerSeq = 0
    this.lowered = false
    this.conflictVersion = null
    this.wrapper = null
    this.wrapperConnected = false
    this.seq = 0
    this.settledSeq = new Map()
    this.waits = []
  }

  get hasUnsaved() {
    return this.inFlight || this.pending.size > 0 || this.scheduled.size > 0
  }

  isActive(field) {
    return this.scheduled.has(field) || this.pending.has(field) || this.inFlightField === field
  }

  schedule(field, value) {
    return new Promise((resolve) => {
      this.cancelScheduled(field)
      const entry = { value, seq: ++this.seq, waiters: [ resolve ] }
      entry.timer = setTimeout(() => this.ready(field), DEBOUNCE_MS)
      this.scheduled.set(field, entry)
      this.changed()
    })
  }

  request(field, value) {
    return new Promise((resolve) => {
      this.cancelScheduled(field)
      this.enqueue(field, { value, seq: ++this.seq, waiters: [ resolve ] })
    })
  }

  // Keeps the last confirmed value but stops its timer, e.g. during IME composition.
  postpone(field) {
    clearTimeout(this.scheduled.get(field)?.timer)
  }

  flush() {
    for (const field of Array.from(this.scheduled.keys())) this.ready(field)
  }

  // Resubmits the held values over the other device's version.
  keepMine() {
    this.lowered = false
    if (this.conflictVersion !== null) this.raise(this.conflictVersion)
    this.conflictVersion = null
    this.held = false
    this.changed()
    this.pump()
  }

  discard() {
    for (const entry of this.scheduled.values()) {
      clearTimeout(entry.timer)
      entry.waiters.forEach((resolve) => resolve("discarded"))
    }
    for (const entry of this.pending.values()) entry.waiters.forEach((resolve) => resolve("discarded"))
    this.scheduled.clear()
    this.pending.clear()
    this.conflictVersion = null
    this.held = false
    this.checkWaits()
    this.changed()
  }

  // A toggle's version is taken only when it can't hide another tab's save in between.
  adopt(version) {
    if (this.lowered || this.inFlight) return
    if (version !== null && version !== undefined && Number(version) === this.version + 1) this.version = Number(version)
  }

  raise(version) {
    if (version !== null && version !== undefined && Number(version) > this.version) this.version = Number(version)
  }

  // An older page lowers the version, so its next save gets an honest 409
  // instead of overwriting newer text.
  attach(wrapper, { version }) {
    if (this.held && wrapper !== this.wrapper) this.discard()
    this.wrapper = wrapper
    this.wrapperConnected = true
    if (Number(version) < this.version) {
      this.version = Number(version)
      this.lowerSeq = this.seq
      this.lowered = true
    } else if (Number(version) > this.version) {
      this.lowered = false
      this.raise(version)
    }
    this.changed()
  }

  detach(wrapper) {
    if (this.wrapper !== wrapper) return
    this.wrapperConnected = false
    this.changed()
  }

  // Resolves once every value unsaved at call time has settled (or the queue
  // is held), so values typed meanwhile can't extend the wait.
  waitForPending(capMs) {
    return new Promise((resolve) => {
      if (!this.hasUnsaved || this.held) return resolve()

      const targets = new Map()
      for (const entries of [ this.pending, this.scheduled ]) {
        for (const [ field, entry ] of entries) targets.set(field, Math.max(targets.get(field) ?? 0, entry.seq))
      }
      if (this.inFlight) targets.set(this.inFlightField, Math.max(targets.get(this.inFlightField) ?? 0, this.inFlightSeq))

      const wait = { targets, resolve }
      wait.timer = setTimeout(() => this.endWait(wait), capMs)
      this.waits.push(wait)
    })
  }

  cancelScheduled(field) {
    const entry = this.scheduled.get(field)
    if (!entry) return
    clearTimeout(entry.timer)
    entry.waiters.forEach((resolve) => resolve("superseded"))
    this.scheduled.delete(field)
  }

  ready(field) {
    const entry = this.scheduled.get(field)
    if (!entry) return
    this.scheduled.delete(field)
    this.enqueue(field, { value: entry.value, seq: entry.seq, waiters: entry.waiters })
  }

  enqueue(field, { value, seq, waiters }) {
    const entry = this.pending.get(field)
    if (entry) {
      entry.value = value
      entry.seq = seq
      entry.waiters.push(...waiters)
    } else {
      this.pending.set(field, { value, seq, waiters })
    }
    this.changed()
    this.pump()
  }

  checkWaits() {
    for (const wait of Array.from(this.waits)) {
      const settled = Array.from(wait.targets).every(([ field, seq ]) => (this.settledSeq.get(field) ?? 0) >= seq || !this.isActive(field))
      if (this.held || settled) this.endWait(wait)
    }
  }

  endWait(wait) {
    clearTimeout(wait.timer)
    this.waits = this.waits.filter((other) => other !== wait)
    wait.resolve()
  }

  changed() {
    this.onChange?.(this)
  }

  async pump() {
    if (this.inFlight || this.held || this.pending.size === 0) return

    const [ field, entry ] = this.pending.entries().next().value
    this.pending.delete(field)
    this.inFlight = true
    this.inFlightField = field
    this.inFlightSeq = entry.seq
    const sentSeq = this.seq

    let outcome
    try {
      const { status, version } = await this.send({ field, value: entry.value, version: this.version })
      if (status === 409) {
        outcome = "conflict"
        this.conflictVersion = version
        // The conflicted value is still unsaved; keep it for keepMine()
        // unless a newer value for the same field is already waiting.
        if (!this.pending.has(field)) this.pending.set(field, { value: entry.value, seq: entry.seq, waiters: [] })
        this.held = true
      } else if (status >= 200 && status <= 299) {
        outcome = "saved"
        // A save sent before a lowering must not undo it.
        if (sentSeq > this.lowerSeq) {
          this.lowered = false
          this.raise(version)
        }
        this.changed()
      } else if (status === 410) {
        // An expired temporary note; the caller stops editing it.
        outcome = "expired"
      } else {
        outcome = "failed"
      }
    } catch {
      outcome = "failed"
    }

    this.inFlight = false
    this.inFlightField = null
    this.settledSeq.set(field, Math.max(this.settledSeq.get(field) ?? 0, entry.seq))
    entry.waiters.forEach((resolve) => resolve(outcome))
    this.checkWaits()
    this.changed()
    this.pump()
  }
}
