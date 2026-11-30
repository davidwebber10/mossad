import type { Env } from './types';

/** The share host, and older share hosts that still have links out (SHARE_ALIASES, comma-separated): each serves the
 * home page, the share links, and the owner API, so a move to a new domain breaks no link sent before it. */
export function isShareHost(host: string, env: Pick<Env, 'SHARE_HOST' | 'SHARE_ALIASES'>): boolean {
  if (host === env.SHARE_HOST) return true;
  return (env.SHARE_ALIASES ?? '').split(',').map((h) => h.trim()).filter(Boolean).includes(host);
}
