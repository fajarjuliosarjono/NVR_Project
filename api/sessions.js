import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

// Penyimpanan refresh token untuk aplikasi mobile. Token asli tidak disimpan, hanya hash SHA-256-nya.
// Setiap refresh memutar (rotate) token: token lama langsung tidak berlaku.

export const REFRESH_TTL_SEC = 30 * 24 * 3600;

const hash = (t) => crypto.createHash('sha256').update(t).digest('hex');

export class SessionStore {
  constructor(dir) {
    this.file = path.join(dir, 'sessions.json');
    fs.mkdirSync(dir, { recursive: true });
    this.items = {};
    if (fs.existsSync(this.file)) {
      try {
        this.items = JSON.parse(fs.readFileSync(this.file, 'utf8')).sessions ?? {};
      } catch {
        this.items = {};
      }
    }
    this.prune();
  }

  save() {
    const tmp = this.file + '.tmp';
    fs.writeFileSync(tmp, JSON.stringify({ sessions: this.items }), { mode: 0o600 });
    fs.renameSync(tmp, this.file);
  }

  prune() {
    const now = Date.now();
    let changed = false;
    for (const [h, s] of Object.entries(this.items)) {
      if (s.expires < now) {
        delete this.items[h];
        changed = true;
      }
    }
    if (changed) this.save();
  }

  issue(username, device = '', created = Date.now()) {
    this.prune();
    const token = 'nvr_rt_' + crypto.randomBytes(32).toString('base64url');
    this.items[hash(token)] = {
      username,
      device: String(device).slice(0, 80),
      created,
      lastUsed: Date.now(),
      expires: Date.now() + REFRESH_TTL_SEC * 1000,
    };
    this.save();
    return token;
  }

  // Memakai token: jika valid, token dihapus dan data sesinya dikembalikan (pemanggil menerbitkan token baru).
  rotate(token) {
    const h = hash(String(token));
    const s = Object.hasOwn(this.items, h) ? this.items[h] : undefined;
    if (!s) return null;
    delete this.items[h];
    this.save();
    return s.expires < Date.now() ? null : s;
  }

  revoke(token) {
    const h = hash(String(token));
    if (Object.hasOwn(this.items, h)) {
      delete this.items[h];
      this.save();
    }
  }

  revokeAllFor(username) {
    for (const [h, s] of Object.entries(this.items)) if (s.username === username) delete this.items[h];
    this.save();
  }

  list(username) {
    return Object.entries(this.items)
      .filter(([, s]) => s.username === username)
      .map(([h, s]) => ({
        id: h.slice(0, 12),
        device: s.device,
        created: Math.floor(s.created / 1000),
        last_used: Math.floor(s.lastUsed / 1000),
        expires: Math.floor(s.expires / 1000),
      }))
      .sort((a, b) => b.last_used - a.last_used);
  }

  revokeById(username, id) {
    for (const [h, s] of Object.entries(this.items)) {
      if (s.username === username && h.startsWith(id) && id.length >= 8) {
        delete this.items[h];
        this.save();
        return true;
      }
    }
    return false;
  }
}
