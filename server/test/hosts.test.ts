import { describe, expect, it } from 'vitest';
import { isShareHost } from '../src/hosts';

const env = { SHARE_HOST: 'notes.example.com', SHARE_ALIASES: 'old.example.org, older.example.net' };

describe('share hosts', () => {
  it('serves the share host', () => {
    expect(isShareHost('notes.example.com', env)).toBe(true);
    expect(isShareHost('notes.example.com', { SHARE_HOST: 'notes.example.com' })).toBe(true);
  });

  it('serves an older share host that still has links out', () => {
    expect(isShareHost('old.example.org', env)).toBe(true);
    expect(isShareHost('older.example.net', env)).toBe(true);
  });

  it('serves no other host', () => {
    expect(isShareHost('other.example.com', env)).toBe(false);
    expect(isShareHost('other.example.com', { SHARE_HOST: 'notes.example.com' })).toBe(false);
    expect(isShareHost('', { SHARE_HOST: 'notes.example.com', SHARE_ALIASES: ' , ' })).toBe(false);
  });
});
