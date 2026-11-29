import { isIP } from 'node:net';

// Only enable forwarded-address parsing when the service is reachable solely
// through the configured trusted reverse proxy. Caddy must overwrite/append
// X-Forwarded-For; the rightmost address is the direct client peer it observed.
export function clientIdentity(req, { trustProxy = false } = {}) {
  if (trustProxy) {
    const forwarded = req.headers?.['x-forwarded-for'];
    if (typeof forwarded === 'string' && forwarded.length <= 1024) {
      const candidates = forwarded.split(',').map(value => value.trim());
      const address = candidates.at(-1);
      if (address && isIP(address)) return 'client-ip:' + address;
    }
  }
  const address = req.socket?.remoteAddress;
  if (typeof address === 'string' && isIP(address)) return 'peer-ip:' + address;
  return 'peer-ip:unknown';
}
