import { describe, expect, it } from 'vitest';
import { releaseDescriptor } from './gamedb.js';

describe('GameDB ROM release descriptor', () => {
  it('treats an ordinary regional ROM as revision 0', () => {
    expect(releaseDescriptor({ name: 'Mega Man X (USA).sfc' }, 'U')).toEqual({
      revision: 0, kind: 'normal', label: null,
    });
  });

  it('reads the canonical filename from the current GameDB romName field', () => {
    expect(releaseDescriptor({ crc32: 'DED53C64', romName: 'Mega Man X (USA) (Rev 1).sfc' }, 'U')).toEqual({
      revision: 1, kind: 'normal', label: null,
    });
  });

  it('extracts a true No-Intro revision', () => {
    expect(releaseDescriptor({ name: 'Mega Man X (USA) (Rev 1).sfc' }, 'U')).toEqual({
      revision: 1, kind: 'normal', label: null,
    });
    expect(releaseDescriptor({ name: 'Rockman X (Japan) (Rev 1).sfc' }, 'J')).toEqual({
      revision: 1, kind: 'normal', label: null,
    });
  });

  it('does not rank collection/service redistributions as numeric revisions', () => {
    expect(releaseDescriptor({ name: 'Mega Man X (USA) (Capcom Town).sfc' }, 'U')).toEqual({
      revision: null, kind: 'special', label: 'Capcom Town',
    });
    expect(releaseDescriptor({ name: 'Mega Man X (USA) (Mega Man X Collection).sfc' }, 'U')).toEqual({
      revision: null, kind: 'special', label: 'Mega Man X Collection',
    });
    expect(releaseDescriptor({ name: 'Mega Man X (World) (En) (Mega Man X Legacy Collection).sfc' }, 'W')).toEqual({
      revision: null, kind: 'special', label: 'Mega Man X Legacy Collection',
    });
  });

  it('keeps language tags out of the special label', () => {
    expect(releaseDescriptor({ name: 'Example (Europe) (En,Fr,De).sfc' }, 'E')).toEqual({
      revision: 0, kind: 'normal', label: null,
    });
  });

  it('returns unknown when no canonical GameDB ROM filename is available', () => {
    expect(releaseDescriptor(null, 'U')).toEqual({ revision: null, kind: 'unknown', label: null });
    expect(releaseDescriptor({ crc32: '1033EBA4' }, 'U')).toEqual({ revision: null, kind: 'unknown', label: null });
  });
});
