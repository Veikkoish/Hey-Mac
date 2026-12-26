import { mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

/// One small JSON file per mailbox. Writes are atomic and finish before the
/// client gets an answer, so an accepted message survives a restart.
export class Store {
  boxes = new Map()

  constructor(dir) {
    this.dir = dir
    if (!dir) return
    mkdirSync(dir, { recursive: true, mode: 0o700 })
    for (const file of readdirSync(dir)) {
      if (!/^[A-Za-z0-9_-]{22}\.json$/.test(file)) continue
      try {
        const box = JSON.parse(readFileSync(join(dir, file), 'utf8'))
        this.boxes.set(box.id, box)
      } catch {
        console.error('Skipping an unreadable mailbox file')
      }
    }
  }

  save(box) {
    this.boxes.set(box.id, box)
    if (!this.dir) return
    const path = join(this.dir, box.id + '.json')
    writeFileSync(path + '.tmp', JSON.stringify(box), { mode: 0o600 })
    renameSync(path + '.tmp', path)
  }

  remove(id) {
    this.boxes.delete(id)
    if (this.dir) rmSync(join(this.dir, id + '.json'), { force: true })
  }
}
