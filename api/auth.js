import jwt from 'jsonwebtoken';

// Token akses (JWT) untuk web (cookie) dan mobile (Bearer), serta token stream bertanda tangan
// untuk URL live/rekaman yang dibuka pemutar native (tidak bisa mengirim header/cookie dengan andal).

export const ACCESS_TTL_SEC = 15 * 60; // token akses mobile
export const STREAM_TTL = { live: 6 * 3600, rec: 2 * 3600 };

export function makeAuth({ JWT_SECRET, users }) {
  const unauthorized = (res) => res.status(401).json({ error: 'belum login', code: 'unauthorized' });

  function userFromPayload(p) {
    const u = users.get(p.sub);
    if (!u || u.tv !== p.tv) throw new Error('stale');
    return { username: p.sub, role: u.role };
  }

  // Token akses: dari header Authorization: Bearer ... atau cookie sesi web.
  function requireAuth(req, res, next) {
    const h = req.headers.authorization ?? '';
    const token = h.startsWith('Bearer ') ? h.slice(7).trim() : (req.cookies?.nvr_session ?? '');
    try {
      const p = jwt.verify(token, JWT_SECRET);
      if (p.typ === 'stream') throw new Error('wrong type'); // token stream tidak boleh dipakai sebagai login
      req.user = userFromPayload(p);
      next();
    } catch {
      unauthorized(res);
    }
  }

  function requireAdmin(req, res, next) {
    if (req.user.role !== 'admin') return res.status(403).json({ error: 'hanya admin', code: 'forbidden' });
    next();
  }

  const signAccess = (username) =>
    jwt.sign({ sub: username, tv: users.get(username).tv, typ: 'access' }, JWT_SECRET, { expiresIn: ACCESS_TTL_SEC });

  // kind: 'live' (ref = id kamera) atau 'rec' (ref = id rekaman)
  const signStream = (username, kind, ref) =>
    jwt.sign({ sub: username, tv: users.get(username).tv, typ: 'stream', kind, ref }, JWT_SECRET, { expiresIn: STREAM_TTL[kind] });

  function verifyStream(token, kind) {
    const p = jwt.verify(token, JWT_SECRET);
    if (p.typ !== 'stream' || p.kind !== kind) throw new Error('wrong token');
    userFromPayload(p);
    return { ref: p.ref, username: p.sub, exp: p.exp };
  }

  return { requireAuth, requireAdmin, signAccess, signStream, verifyStream };
}
