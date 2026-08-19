import { describe, expect, it } from 'vitest';
import type { Entry } from './models';
import {
  buildLibraryIndex,
  LIBRARY_INDEX_HEADER_SIZE,
  LIBRARY_INDEX_MAGIC,
  LIBRARY_INDEX_RECORD_SIZE,
  LIBRARY_INDEX_REVISION_UNKNOWN,
  LIBRARY_INDEX_VERSION,
  LibraryIndexReleaseKind,
  libraryIndexReleases,
  validateLibraryIndex,
} from './library-index';

function entry(p: Partial<Entry>): Entry {
  return {
    id: 'x', title: 'Game', file: 'Game.sfc', folder: 'Games', system: 'SNES', crc: '', size: 0,
    matched: false, cover: 'none', cheats: 'none', save: false,
    ...p,
  };
}

function zstr(data: Uint8Array, base: number, rel: number): string {
  let end = base + rel;
  while (end < data.length && data[end] !== 0) end++;
  return new TextDecoder().decode(data.subarray(base + rel, end));
}

describe('library.idx v1', () => {
  it('groups regional releases by the same GameDB id and keeps unmatched ROMs ungrouped', () => {
    const releases = libraryIndexReleases([
      entry({ id: 'u', title: 'Contra III - The Alien Wars', file: 'Contra III (USA).sfc', gamedbId: 'contra', gamedbRegionBucket: 'U' }),
      entry({ id: 'j', title: 'Contra Spirits', file: 'Contra Spirits (Japan).sfc', gamedbId: 'contra', gamedbRegionBucket: 'J' }),
      entry({ id: 'h', title: 'Private Hack', file: 'Private Hack.sfc', gamedbId: undefined, region: 'USA' }),
    ]);
    expect(releases[0].groupId).toBeGreaterThan(0);
    expect(releases[1].groupId).toBe(releases[0].groupId);
    expect(releases[2].groupId).toBe(0);
    expect(releases.map((r) => r.region)).toEqual(['U', 'J', 'USA']);
  });

  it('keeps normal revisions separate from special redistributions', () => {
    const releases = libraryIndexReleases([
      entry({ id: 'r0', file: 'Mega Man X (USA).sfc', gamedbId: 'mmx', gamedbReleaseKind: 'normal', gamedbReleaseRevision: 0 }),
      entry({ id: 'r1', file: 'Mega Man X (USA) (Rev 1).sfc', gamedbId: 'mmx', gamedbReleaseKind: 'normal', gamedbReleaseRevision: 1 }),
      entry({ id: 'ct', file: 'Mega Man X (USA) (Capcom Town).sfc', gamedbId: 'mmx', gamedbReleaseKind: 'special', gamedbReleaseRevision: null, gamedbReleaseLabel: 'Capcom Town' }),
    ]);
    expect(releases.map((r) => r.revision)).toEqual([0, 1, LIBRARY_INDEX_REVISION_UNKNOWN]);
    expect(releases.map((r) => r.releaseKind)).toEqual([
      LibraryIndexReleaseKind.Normal,
      LibraryIndexReleaseKind.Normal,
      LibraryIndexReleaseKind.Special,
    ]);
    expect(releases[2].releaseLabel).toBe('Capcom Town');
  });

  it('writes the documented little-endian header, release fields and deduplicated strings', () => {
    const data = buildLibraryIndex([
      entry({
        title: 'Mega Man X', file: 'Mega Man X (USA) (Rev 1).sfc', folder: 'Games/Action',
        gamedbId: 'mmx', gamedbRegionBucket: 'U', gamedbReleaseKind: 'normal', gamedbReleaseRevision: 1,
        developer: 'Capcom', genre: 'Action, Platform', releaseYear: 1994, players: '1', specialChip: null,
      }),
    ]);
    const view = new DataView(data.buffer);
    expect(new TextDecoder().decode(data.subarray(0, 8))).toBe(LIBRARY_INDEX_MAGIC);
    expect(view.getUint16(8, true)).toBe(LIBRARY_INDEX_VERSION);
    expect(view.getUint16(10, true)).toBe(LIBRARY_INDEX_HEADER_SIZE);
    expect(view.getUint16(12, true)).toBe(LIBRARY_INDEX_RECORD_SIZE);
    expect(view.getUint32(16, true)).toBe(1);
    const records = view.getUint32(20, true);
    const strings = view.getUint32(24, true);
    expect(records).toBe(32);
    expect(strings).toBe(32 + 48);
    expect(view.getUint32(28, true)).toBe(data.byteLength);
    const p = records;
    expect(zstr(data, strings, view.getUint32(p + 0, true))).toBe('Games/Action/Mega Man X (USA) (Rev 1).sfc');
    expect(zstr(data, strings, view.getUint32(p + 4, true))).toBe('Mega Man X');
    expect(zstr(data, strings, view.getUint32(p + 8, true))).toBe('Capcom');
    expect(zstr(data, strings, view.getUint32(p + 24, true))).toBe('U');
    expect(zstr(data, strings, view.getUint32(p + 28, true))).toBe('');
    expect(view.getUint32(p + 32, true)).toBeGreaterThan(0);
    expect(view.getUint16(p + 36, true)).toBe(1994);
    expect(view.getUint8(p + 38)).toBe(1);
    expect(view.getUint8(p + 39)).toBe(LibraryIndexReleaseKind.Normal);
  });
});



  it('validates a complete index and rejects truncation/corruption', () => {
    const good = buildLibraryIndex([entry({ gamedbId: 'x', gamedbReleaseKind: 'normal', gamedbReleaseRevision: 0 })]);
    expect(validateLibraryIndex(good)).toBe(true);
    expect(validateLibraryIndex(good.subarray(0, good.length - 1))).toBe(false);
    const badMagic = good.slice(); badMagic[0] ^= 0xff;
    expect(validateLibraryIndex(badMagic)).toBe(false);
    const badKind = good.slice(); badKind[LIBRARY_INDEX_HEADER_SIZE + 39] = 99;
    expect(validateLibraryIndex(badKind)).toBe(false);
  });
describe('library index sort projections', () => {
  it('encodes lexical metadata ranks and numeric max players in reserved v1 bytes', () => {
    const entries = [
      { file: 'B.sfc', title: 'B', developer: 'Zeta', genre: 'RPG', specialChip: 'SA-1', players: '1-2' },
      { file: 'A.sfc', title: 'A', developer: 'Alpha', genre: 'Action', specialChip: '', players: '1' },
    ] as any;
    const idx = buildLibraryIndex(entries);
    const v = new DataView(idx.buffer, idx.byteOffset, idx.byteLength);
    const p0 = LIBRARY_INDEX_HEADER_SIZE;
    const p1 = p0 + LIBRARY_INDEX_RECORD_SIZE;
    expect(v.getUint8(p0 + 41)).toBe(2);
    expect(v.getUint8(p1 + 41)).toBe(1);
    expect(v.getUint16(p0 + 42, true)).toBeGreaterThan(v.getUint16(p1 + 42, true)); // RPG > Action
    expect(v.getUint16(p0 + 44, true)).toBeGreaterThan(v.getUint16(p1 + 44, true)); // Zeta > Alpha
    expect(v.getUint16(p1 + 46, true)).toBe(0); // missing chip
  });
});
