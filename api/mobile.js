import fs from 'node:fs';
import path from 'node:path';
import express from 'express';
import { createProxyMiddleware } from 'http-proxy-middleware';
import { ACCESS_TTL_SEC, STREAM_TTL } from './auth.js';
import { REFRESH_TTL_SEC } from './sessions.js';

// API versi 1 untuk aplikasi mobile (Android/iOS): /v1/*
// Autentikasi memakai Authorization: Bearer <access_token> (+ refresh token). URL live/rekaman
// untuk pemutar native bertoken di path: /s/<token>/live/... dan /s/<token>/rec.

class HttpError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export function mountMobile(app, { users, sessions, auth, rate, RECORDER_URL, MEDIAMTX_HLS_URL, PUBLIC_URL, here, dist }) {
  const { requireAuth, requireAdmin } = auth;
  const r = express.Router();
  const json = express.json({ limit: '8kb' });

  const handle = (fn) => (req, res, next) =>
    Promise.resolve(fn(req, res, next)).catch((e) => {
      if (e instanceof HttpError) return res.status(e.status).json({ error: e.message, code: e.code });
      console.error('v1 error:', e);
      res.status(500).json({ error: 'kesalahan server', code: 'internal' });
    });
  // Error validasi dari UserStore (pesan sudah berbahasa Indonesia) dipetakan ke 400.
  const userOp = (fn) => {
    try {
      return fn();
    } catch (e) {
      throw new HttpError(400, 'bad_request', e.message);
    }
  };
  const intParam = (v, name = 'id') => {
    const n = Number(v);
    if (!Number.isInteger(n) || n <= 0) throw new HttpError(400, 'bad_request', `${name} tidak valid`);
    return n;
  };
  const optInt = (v, name, min = 0) => {
    if (v === undefined || v === '') return undefined;
    const n = Number(v);
    if (!Number.isInteger(n) || n < min) throw new HttpError(400, 'bad_request', `${name} tidak valid`);
    return n;
  };
  const base = (req) => (PUBLIC_URL || `${req.protocol}://${req.get('host')}`).replace(/\/$/, '');

  async function rec(method, p, body) {
    let resp;
    try {
      resp = await fetch(RECORDER_URL + p, {
        method,
        headers: body ? { 'Content-Type': 'application/json' } : {},
        body: body ? JSON.stringify(body) : undefined,
        signal: AbortSignal.timeout(30000),
      });
    } catch {
      throw new HttpError(502, 'upstream_error', 'recorder tidak dapat dihubungi');
    }
    const text = await resp.text();
    let data = null;
    try {
      data = text ? JSON.parse(text) : null;
    } catch {
      /* bukan JSON */
    }
    if (!resp.ok) {
      if (resp.status === 404) throw new HttpError(404, 'not_found', data?.error || 'tidak ditemukan');
      if (resp.status >= 500) throw new HttpError(502, 'upstream_error', data?.error || 'kesalahan di recorder');
      throw new HttpError(resp.status, 'bad_request', data?.error || 'permintaan ditolak');
    }
    return { data, headers: resp.headers };
  }

  // ---------- publik ----------
  r.get('/health', (req, res) => res.json({ status: 'ok', api_version: 1, time: Math.floor(Date.now() / 1000) }));
  r.get('/openapi.yaml', (req, res) => res.type('application/yaml').send(fs.readFileSync(path.join(here, 'openapi.yaml'), 'utf8')));

  // Rilis aplikasi terbaru (publik) untuk pengecekan update dari dalam aplikasi.
  r.get('/app/latest', handle(async (req, res) => {
    const platform = String(req.query.platform ?? '');
    if (!['ios', 'android'].includes(platform)) throw new HttpError(400, 'bad_request', 'platform harus ios atau android');
    const l = dist.latest(req, platform);
    if (!l) throw new HttpError(404, 'not_found', 'belum ada rilis untuk platform ini');
    res.set('Cache-Control', 'no-cache').json(l);
  }));

  // ---------- autentikasi ----------
  function tokenResponse(username, device, created) {
    const refresh = sessions.issue(username, device, created);
    return {
      token_type: 'Bearer',
      access_token: auth.signAccess(username),
      expires_in: ACCESS_TTL_SEC,
      refresh_token: refresh,
      refresh_expires_in: REFRESH_TTL_SEC,
      user: { username, role: users.get(username).role },
    };
  }

  r.post('/auth/login', json, handle(async (req, res) => {
    if (rate.tooMany(req.ip)) throw new HttpError(429, 'rate_limited', 'terlalu banyak percobaan, coba lagi nanti');
    const { username = '', password = '', device_name = '' } = req.body ?? {};
    const u = users.verify(String(username), String(password));
    if (!u) {
      rate.noteFail(req.ip);
      throw new HttpError(401, 'invalid_credentials', 'username atau password salah');
    }
    rate.clear(req.ip);
    res.json(tokenResponse(String(username), String(device_name)));
  }));

  r.post('/auth/refresh', json, handle(async (req, res) => {
    if (rate.tooMany(req.ip)) throw new HttpError(429, 'rate_limited', 'terlalu banyak percobaan, coba lagi nanti');
    const s = sessions.rotate(String(req.body?.refresh_token ?? ''));
    if (!s || !users.get(s.username)) {
      rate.noteFail(req.ip);
      throw new HttpError(401, 'invalid_refresh_token', 'refresh token tidak valid atau sudah kedaluwarsa, silakan login ulang');
    }
    res.json(tokenResponse(s.username, s.device, s.created));
  }));

  r.post('/auth/logout', json, handle(async (req, res) => {
    if (req.body?.refresh_token) sessions.revoke(String(req.body.refresh_token));
    res.json({ ok: true });
  }));

  // ---------- semua endpoint berikut wajib login ----------
  r.use(requireAuth);

  r.get('/me', (req, res) => res.json({ username: req.user.username, role: req.user.role }));

  r.post('/me/password', json, handle(async (req, res) => {
    const { current = '', password = '', device_name = '' } = req.body ?? {};
    if (!users.verify(req.user.username, String(current))) throw new HttpError(400, 'wrong_password', 'password lama salah');
    userOp(() => users.setPassword(req.user.username, String(password)));
    sessions.revokeAllFor(req.user.username); // semua perangkat harus login ulang
    res.json(tokenResponse(req.user.username, String(device_name))); // perangkat ini tetap masuk
  }));

  r.get('/me/sessions', (req, res) => res.json({ items: sessions.list(req.user.username) }));
  r.delete('/me/sessions/:id', handle(async (req, res) => {
    if (!sessions.revokeById(req.user.username, String(req.params.id))) throw new HttpError(404, 'not_found', 'sesi tidak ditemukan');
    res.status(204).end();
  }));

  // ---------- kamera ----------
  r.get('/cameras', handle(async (req, res) => {
    const { data } = await rec('GET', '/cameras');
    res.json({ items: data });
  }));
  r.post('/cameras', requireAdmin, json, handle(async (req, res) => {
    const { name = '', rtsp_url = '', enabled = true } = req.body ?? {};
    const { data } = await rec('POST', '/cameras', { name: String(name), rtsp_url: String(rtsp_url), enabled: Boolean(enabled) });
    res.status(201).json(data);
  }));
  r.delete('/cameras/:id', requireAdmin, handle(async (req, res) => {
    await rec('DELETE', `/cameras/${intParam(req.params.id)}`);
    res.status(204).end();
  }));
  r.post('/cameras/:id/:action', requireAdmin, handle(async (req, res) => {
    if (!['start', 'stop'].includes(req.params.action)) throw new HttpError(404, 'not_found', 'aksi tidak dikenal');
    await rec('POST', `/cameras/${intParam(req.params.id)}/${req.params.action}`);
    res.status(204).end();
  }));

  // URL live (HLS) bertoken untuk AVPlayer / ExoPlayer.
  r.get('/cameras/:id/live', handle(async (req, res) => {
    const id = intParam(req.params.id);
    const { data } = await rec('GET', '/cameras');
    if (!data.some((c) => c.id === id)) throw new HttpError(404, 'not_found', 'kamera tidak ditemukan');
    const token = auth.signStream(req.user.username, 'live', id);
    const p = `/s/${token}/live/cam${id}/index.m3u8`;
    res.json({ type: 'hls', url: base(req) + p, path: p, expires_at: Math.floor(Date.now() / 1000) + STREAM_TTL.live });
  }));

  // ---------- rekaman ----------
  r.get('/recordings', handle(async (req, res) => {
    const { location = '', camera_id, from, to } = req.query;
    if (location && !['local', 'drive'].includes(String(location))) throw new HttpError(400, 'bad_request', 'location harus local atau drive');
    const limit = Math.min(optInt(req.query.limit, 'limit', 1) ?? 100, 500);
    const offset = optInt(req.query.offset, 'offset', 0) ?? 0;
    const q = new URLSearchParams({ limit: String(limit), offset: String(offset) });
    if (location) q.set('location', String(location));
    for (const [k, v] of [['camera_id', optInt(camera_id, 'camera_id', 1)], ['from', optInt(from, 'from', 0)], ['to', optInt(to, 'to', 0)]]) {
      if (v !== undefined) q.set(k, String(v));
    }
    const [{ data, headers }, cams] = await Promise.all([rec('GET', '/recordings?' + q), rec('GET', '/cameras')]);
    const names = Object.fromEntries(cams.data.map((c) => [c.id, c.name]));
    res.json({
      total: Number(headers.get('X-Total-Count') ?? data.length),
      limit,
      offset,
      items: data.map((x) => ({
        id: x.id,
        camera_id: x.camera_id,
        camera_name: names[x.camera_id] ?? null,
        start: x.start,
        size: x.size,
        local: x.local,
        uploaded: x.uploaded,
        location: x.local ? (x.uploaded ? 'local+drive' : 'local') : 'drive',
      })),
    });
  }));

  // URL putar/unduh rekaman bertoken (mendukung Range, jadi seek bisa).
  r.get('/recordings/:id/stream', handle(async (req, res) => {
    const id = intParam(req.params.id);
    const token = auth.signStream(req.user.username, 'rec', id);
    const p = `/s/${token}/rec`;
    res.json({
      type: 'mp4',
      url: base(req) + p,
      download_url: base(req) + p + '?dl=1',
      expires_at: Math.floor(Date.now() / 1000) + STREAM_TTL.rec,
    });
  }));

  r.post('/recordings/sync', requireAdmin, handle(async (req, res) => {
    const { data } = await rec('POST', '/recordings/sync');
    res.status(202).json(data);
  }));

  // ---------- monitoring (admin) ----------
  r.get('/status', requireAdmin, handle(async (req, res) => {
    const { data } = await rec('GET', '/status');
    res.json(data);
  }));

  // ---------- pengguna (admin) ----------
  r.get('/users', requireAdmin, (req, res) => res.json({ items: users.list() }));
  r.post('/users', requireAdmin, json, handle(async (req, res) => {
    const { username = '', password = '', role = 'viewer' } = req.body ?? {};
    userOp(() => users.create(String(username).trim(), String(password), String(role)));
    res.status(201).json({ ok: true });
  }));
  r.put('/users/:name', requireAdmin, json, handle(async (req, res) => {
    const name = req.params.name;
    const { role, password } = req.body ?? {};
    if (role !== undefined && name === req.user.username && role !== 'admin') {
      throw new HttpError(400, 'bad_request', 'tidak bisa menurunkan role diri sendiri');
    }
    if (role !== undefined) userOp(() => users.setRole(name, String(role)));
    if (password) {
      userOp(() => users.setPassword(name, String(password)));
      sessions.revokeAllFor(name);
    }
    res.json({ ok: true });
  }));
  r.delete('/users/:name', requireAdmin, handle(async (req, res) => {
    if (req.params.name === req.user.username) throw new HttpError(400, 'bad_request', 'tidak bisa menghapus akun sendiri');
    userOp(() => users.remove(req.params.name));
    sessions.revokeAllFor(req.params.name);
    res.status(204).end();
  }));

  r.use((req, res) => res.status(404).json({ error: 'endpoint tidak ditemukan', code: 'not_found' }));
  app.use('/v1', r);

  // ---------- URL stream bertoken (di luar /v1) ----------
  const streamAuth = (kind) => (req, res, next) => {
    try {
      req.stream = auth.verifyStream(req.params.token, kind);
    } catch {
      return res.status(401).json({ error: 'token stream tidak valid atau kedaluwarsa', code: 'unauthorized' });
    }
    if (req.method !== 'GET' && req.method !== 'HEAD') return res.status(405).end();
    req.wantDownload = Boolean(req.query.dl); // dibaca sekarang: req.url ditulis ulang oleh proxy
    next();
  };

  app.use(
    '/s/:token/live',
    streamAuth('live'),
    (req, res, next) => (req.path.startsWith(`/cam${req.stream.ref}/`) ? next() : res.status(403).json({ error: 'token tidak berlaku untuk kamera ini', code: 'forbidden' })),
    createProxyMiddleware({
      target: MEDIAMTX_HLS_URL,
      changeOrigin: true,
      pathRewrite: { '^/s/[^/]+/live': '' },
      on: {
        proxyRes: (proxyRes, req) => {
          // mediamtx mengarahkan ke /<path>?cookieCheck=1; pertahankan prefix token agar tetap lewat proxy.
          const loc = proxyRes.headers.location;
          const prefix = req.originalUrl.match(/^\/s\/[^/]+\/live/)?.[0];
          if (loc && prefix && loc.startsWith('/')) proxyRes.headers.location = prefix + loc;
          delete proxyRes.headers['set-cookie'];
        },
      },
    }),
  );

  app.use(
    '/s/:token/rec',
    streamAuth('rec'),
    createProxyMiddleware({
      target: RECORDER_URL,
      changeOrigin: true,
      pathRewrite: (p, req) => `/recordings/${req.stream.ref}/file`,
      on: {
        proxyRes: (proxyRes, req) => {
          if (req.wantDownload) proxyRes.headers['content-disposition'] = `attachment; filename="rekaman_${req.stream.ref}.mp4"`;
        },
      },
    }),
  );
}
