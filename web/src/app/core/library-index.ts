import type { Entry } from './models';

/** Binary library index consumed by the sd2snes+ firmware.
 *
 * Layout (little-endian):
 *   32-byte header
 *   N fixed-size 48-byte release records
 *   NUL-terminated UTF-8 string table
 *
 * Bytes 41..47 of each record are runtime sort projections generated here:
 * max players (u8), genre/developer/special-chip lexical ranks (u16 each).
 *
 * The index is intentionally a projection of data the Manager already has after Identify. The MCU
 * never scans thousands of per-game YAML files just to sort/search. GameDB ids are compacted to
 * run-local uint32 group ids: equal GameDB ids => equal group ids; 0 => do not group.
 *
 * Region and release metadata are selection dimensions, not sort dimensions. With regional grouping
 * enabled, firmware first chooses the preferred region, then a normal revision (Latest/Original),
 * while special redistributions stay selectable but never outrank normal cartridge revisions.
 */
export const LIBRARY_INDEX_MAGIC = 'S2LIBIDX';
export const LIBRARY_INDEX_VERSION = 1;
export const LIBRARY_INDEX_HEADER_SIZE = 32;
export const LIBRARY_INDEX_RECORD_SIZE = 48;
export const LIBRARY_INDEX_REVISION_UNKNOWN = 0xff;

export const enum LibraryIndexFlags {
  None = 0,
  MatchedGameDb = 1 << 0,
}

export const enum LibraryIndexReleaseKind {
  Unknown = 0,
  Normal = 1,
  Special = 2,
}

/** Metadata retained for one ROM/release in the binary index. Exported for tests and future UI. */
export interface LibraryIndexRelease {
  path: string;
  title: string;
  developer: string;
  genre: string;
  specialChip: string;
  players: string;
  region: string;
  releaseLabel: string;
  groupId: number;
  year: number;
  /** 0 = original/Rev 0, 1 = Rev 1...; 255 = unknown/not applicable (special variant). */
  revision: number;
  releaseKind: LibraryIndexReleaseKind;
  flags: number;
  /** Runtime sort projections. 0 is always unknown and sorts last. */
  playersMax: number;
  genreRank: number;
  developerRank: number;
  specialChipRank: number;
}

const enc = new TextEncoder();

function cardPath(e: Entry): string {
  const folder = (e.folder || '').replace(/^\/+|\/+$/g, '');
  const file = (e.file || '').replace(/^\/+/, '');
  return folder ? `${folder}/${file}` : file;
}

function releaseKind(e: Entry): LibraryIndexReleaseKind {
  if (e.gamedbReleaseKind === 'normal') return LibraryIndexReleaseKind.Normal;
  if (e.gamedbReleaseKind === 'special') return LibraryIndexReleaseKind.Special;
  return LibraryIndexReleaseKind.Unknown;
}

/**
 * Build compact releases from the Manager's live entries. Group ids are deterministic for a given
 * entry set (assigned by lexicographically-sorted GameDB id), but deliberately have no persistence
 * semantics: the firmware only needs equality inside this index.
 */
export function libraryIndexReleases(entries: readonly Entry[]): LibraryIndexRelease[] {
  const gameIds = [...new Set(entries.map((e) => e.gamedbId).filter((v): v is string => !!v))].sort();
  const groupIds = new Map(gameIds.map((id, i) => [id, i + 1] as const));

  return entries
    .filter((e) => !!e.file)
    .map((e) => {
      const kind = releaseKind(e);
      const revision = kind === LibraryIndexReleaseKind.Normal
        && Number.isInteger(e.gamedbReleaseRevision)
        && (e.gamedbReleaseRevision as number) >= 0
        && (e.gamedbReleaseRevision as number) < LIBRARY_INDEX_REVISION_UNKNOWN
          ? (e.gamedbReleaseRevision as number)
          : LIBRARY_INDEX_REVISION_UNKNOWN;
      return {
        path: cardPath(e),
        title: e.title || e.file,
        developer: e.developer || '',
        genre: e.genre || '',
        specialChip: e.specialChip || '',
        players: e.players || '',
        // Prefer the region bucket selected by GameDB. Filename-derived region is only a fallback for
        // unmatched/legacy entries. The bucket is the exact facet that selected title/assets/manuals.
        region: e.gamedbRegionBucket || e.region || '',
        releaseLabel: kind === LibraryIndexReleaseKind.Special ? (e.gamedbReleaseLabel || '') : '',
        groupId: e.gamedbId ? (groupIds.get(e.gamedbId) || 0) : 0,
        year: Number.isInteger(e.releaseYear) && (e.releaseYear as number) > 0 && (e.releaseYear as number) <= 0xffff
          ? (e.releaseYear as number)
          : 0,
        revision,
        releaseKind: kind,
        flags: e.gamedbId ? LibraryIndexFlags.MatchedGameDb : LibraryIndexFlags.None,
        playersMax: maxPlayers(e.players || ''),
        genreRank: 0,
        developerRank: 0,
        specialChipRank: 0,
      };
    });
}


function maxPlayers(value: string): number {
  let best = 0;
  for (const m of value.matchAll(/\d+/g)) best = Math.max(best, Number(m[0]) || 0);
  return Math.min(best, 0xff);
}

/** Assign case-insensitive lexical ids so the MCU can sort metadata without
 * rereading strings from the SD card for every comparison. 0 is reserved for
 * missing metadata and therefore remains last in either sort direction. */
function lexicalRanks(values: readonly string[]): Map<string, number> {
  const norm = (v: string) => v.trim().toLocaleLowerCase('en-US');
  const unique = [...new Set(values.map(norm).filter(Boolean))].sort((a, b) => a < b ? -1 : a > b ? 1 : 0);
  return new Map(unique.map((v, i) => [v, i + 1] as const));
}

class StringTable {
  private readonly bytes: number[] = [0]; // offset 0 is always the empty string
  private readonly offsets = new Map<string, number>([['', 0]]);

  add(value: string): number {
    const prior = this.offsets.get(value);
    if (prior != null) return prior;
    const offset = this.bytes.length;
    const encoded = enc.encode(value);
    for (const b of encoded) this.bytes.push(b);
    this.bytes.push(0);
    this.offsets.set(value, offset);
    return offset;
  }

  toUint8Array(): Uint8Array { return Uint8Array.from(this.bytes); }
}

/** Encode the current library into /sd2snes/library.idx. */
export function buildLibraryIndex(entries: readonly Entry[]): Uint8Array {
  const releases = libraryIndexReleases(entries);
  const strings = new StringTable();
  const genreRanks = lexicalRanks(releases.map((r) => r.genre));
  const developerRanks = lexicalRanks(releases.map((r) => r.developer));
  const specialChipRanks = lexicalRanks(releases.map((r) => r.specialChip));
  const rankKey = (v: string) => v.trim().toLocaleLowerCase('en-US');

  const rows = releases.map((r) => ({
    path: strings.add(r.path),
    title: strings.add(r.title),
    developer: strings.add(r.developer),
    genre: strings.add(r.genre),
    specialChip: strings.add(r.specialChip),
    players: strings.add(r.players),
    region: strings.add(r.region),
    releaseLabel: strings.add(r.releaseLabel),
    groupId: r.groupId,
    year: r.year,
    revision: r.revision,
    releaseKind: r.releaseKind,
    flags: r.flags,
    playersMax: r.playersMax,
    genreRank: genreRanks.get(rankKey(r.genre)) || 0,
    developerRank: developerRanks.get(rankKey(r.developer)) || 0,
    specialChipRank: specialChipRanks.get(rankKey(r.specialChip)) || 0,
  }));

  const stringBytes = strings.toUint8Array();
  const recordsOffset = LIBRARY_INDEX_HEADER_SIZE;
  const stringsOffset = recordsOffset + rows.length * LIBRARY_INDEX_RECORD_SIZE;
  const fileSize = stringsOffset + stringBytes.byteLength;
  const out = new Uint8Array(fileSize);
  const view = new DataView(out.buffer);

  out.set(enc.encode(LIBRARY_INDEX_MAGIC), 0);
  view.setUint16(8, LIBRARY_INDEX_VERSION, true);
  view.setUint16(10, LIBRARY_INDEX_HEADER_SIZE, true);
  view.setUint16(12, LIBRARY_INDEX_RECORD_SIZE, true);
  view.setUint16(14, 0, true); // header flags, reserved
  view.setUint32(16, rows.length, true);
  view.setUint32(20, recordsOffset, true);
  view.setUint32(24, stringsOffset, true);
  view.setUint32(28, fileSize, true);

  rows.forEach((r, i) => {
    const p = recordsOffset + i * LIBRARY_INDEX_RECORD_SIZE;
    view.setUint32(p + 0, r.path, true);
    view.setUint32(p + 4, r.title, true);
    view.setUint32(p + 8, r.developer, true);
    view.setUint32(p + 12, r.genre, true);
    view.setUint32(p + 16, r.specialChip, true);
    view.setUint32(p + 20, r.players, true);
    view.setUint32(p + 24, r.region, true);
    view.setUint32(p + 28, r.releaseLabel, true);
    view.setUint32(p + 32, r.groupId, true);
    view.setUint16(p + 36, r.year, true);
    view.setUint8(p + 38, r.revision);
    view.setUint8(p + 39, r.releaseKind);
    view.setUint8(p + 40, r.flags);
    view.setUint8(p + 41, r.playersMax);
    view.setUint16(p + 42, r.genreRank, true);
    view.setUint16(p + 44, r.developerRank, true);
    view.setUint16(p + 46, r.specialChipRank, true);
  });

  out.set(stringBytes, stringsOffset);
  return out;
}


/** Validate a complete library.idx blob exactly as the firmware's defensive opener does,
 * plus per-record string/release invariants. This is used after writing to removable media
 * so a failed/partial close is caught while the Manager still has the card open. */
export function validateLibraryIndex(data: Uint8Array): boolean {
  if (data.byteLength < LIBRARY_INDEX_HEADER_SIZE) return false;
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  if (new TextDecoder().decode(data.subarray(0, 8)) !== LIBRARY_INDEX_MAGIC) return false;
  if (view.getUint16(8, true) !== LIBRARY_INDEX_VERSION) return false;
  if (view.getUint16(10, true) !== LIBRARY_INDEX_HEADER_SIZE) return false;
  if (view.getUint16(12, true) !== LIBRARY_INDEX_RECORD_SIZE) return false;
  const count = view.getUint32(16, true);
  const records = view.getUint32(20, true);
  const strings = view.getUint32(24, true);
  const fileSize = view.getUint32(28, true);
  if (fileSize !== data.byteLength || records < LIBRARY_INDEX_HEADER_SIZE || strings < records || strings > fileSize) return false;
  if (count > Math.floor((strings - records) / LIBRARY_INDEX_RECORD_SIZE)) return false;
  if (records + count * LIBRARY_INDEX_RECORD_SIZE !== strings) return false;
  if (strings >= fileSize || data[strings] !== 0) return false; // mandatory empty-string sentinel
  const tableSize = fileSize - strings;
  const hasZ = (rel: number): boolean => {
    if (rel < 0 || rel >= tableSize) return false;
    for (let p = strings + rel; p < fileSize; p++) if (data[p] === 0) return true;
    return false;
  };
  for (let i = 0; i < count; i++) {
    const p = records + i * LIBRARY_INDEX_RECORD_SIZE;
    for (const off of [0, 4, 8, 12, 16, 20, 24, 28]) if (!hasZ(view.getUint32(p + off, true))) return false;
    const revision = view.getUint8(p + 38);
    const kind = view.getUint8(p + 39);
    if (kind > LibraryIndexReleaseKind.Special) return false;
    if (kind === LibraryIndexReleaseKind.Normal && revision === LIBRARY_INDEX_REVISION_UNKNOWN) return false;
    if (kind === LibraryIndexReleaseKind.Special && revision !== LIBRARY_INDEX_REVISION_UNKNOWN) return false;
  }
  return true;
}
