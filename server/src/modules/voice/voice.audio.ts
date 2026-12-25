/** Magic-byte sniffing and cheap duration parsing. Pure; the bytes are untrusted. */
export type AudioKind = 'mp4' | 'aac' | 'mp3' | 'ogg' | 'webm' | 'wav' | 'flac';

/** What we tell the provider, derived from the sniffed bytes, never from the client's claim. */
export const PROVIDER_MIME: Record<AudioKind, string> = {
  mp4: 'audio/mp4',
  aac: 'audio/aac',
  mp3: 'audio/mpeg',
  ogg: 'audio/ogg',
  webm: 'audio/webm',
  wav: 'audio/wav',
  flac: 'audio/flac',
};

// Claimed Content-Type -> kinds whose bytes may carry it. m4a and raw AAC are interchangeable in the wild (recorders mislabel them).
const FAMILY: Record<string, AudioKind[]> = {
  'audio/mp4': ['mp4', 'aac'],
  'audio/m4a': ['mp4', 'aac'],
  'audio/x-m4a': ['mp4', 'aac'],
  'audio/aac': ['aac', 'mp4'],
  'audio/x-aac': ['aac', 'mp4'],
  'audio/3gpp': ['mp4'],
  'audio/mpeg': ['mp3'],
  'audio/mp3': ['mp3'],
  'audio/ogg': ['ogg'],
  'audio/opus': ['ogg'],
  'audio/webm': ['webm'],
  'audio/wav': ['wav'],
  'audio/x-wav': ['wav'],
  'audio/wave': ['wav'],
  'audio/vnd.wave': ['wav'],
  'audio/flac': ['flac'],
  'audio/x-flac': ['flac'],
};

export const ALLOWED_MIMES = Object.keys(FAMILY);
export const normalizeMime = (m: unknown) =>
  typeof m === 'string' ? m.split(';')[0].trim().toLowerCase() : '';

export function sniff(b: Buffer): AudioKind | null {
  if (b.length < 12) return null;
  const s = (from: number, str: string) =>
    b.toString('latin1', from, from + str.length) === str;
  if (s(4, 'ftyp')) return 'mp4';
  if (s(0, 'OggS')) return 'ogg';
  if (s(0, 'fLaC')) return 'flac';
  if (s(0, 'RIFF') && s(8, 'WAVE')) return 'wav';
  if (b[0] === 0x1a && b[1] === 0x45 && b[2] === 0xdf && b[3] === 0xa3)
    return 'webm';
  if (s(0, 'ID3')) return 'mp3';
  if (b[0] === 0xff) {
    if ((b[1] & 0xf6) === 0xf0) return 'aac'; // ADTS: 0xFFF1 / 0xFFF9 (layer bits 00)
    if (
      (b[1] & 0xe0) === 0xe0 &&
      ((b[1] >> 1) & 3) !== 0 &&
      ((b[1] >> 3) & 3) !== 1
    )
      return 'mp3'; // MPEG frame sync
  }
  return null;
}

/** True when the claimed Content-Type is allowed and the sniffed bytes are consistent with it. */
export const claimMatches = (claimed: string, kind: AudioKind) =>
  FAMILY[claimed]?.includes(kind) ?? false;

/** Duration in seconds for WAV and MP4/M4A (cheap header parse); null when unknown or malformed. */
export function durationSeconds(b: Buffer, kind: AudioKind): number | null {
  try {
    return kind === 'wav' ? wav(b) : kind === 'mp4' ? mp4(b) : null;
  } catch {
    return null;
  }
}

function wav(b: Buffer): number | null {
  let byteRate = 0;
  for (let p = 12; p + 8 <= b.length; ) {
    const id = b.toString('latin1', p, p + 4);
    const size = b.readUInt32LE(p + 4);
    if (id === 'fmt ' && p + 20 <= b.length) byteRate = b.readUInt32LE(p + 16);
    if (id === 'data') {
      const n =
        size === 0xffffffff || p + 8 + size > b.length
          ? b.length - p - 8
          : size; // streamed/truncated files: use what is there
      return byteRate > 0 ? n / byteRate : null;
    }
    p += 8 + size + (size & 1);
  }
  return null;
}

/** Walks boxes: moov > mvhd gives timescale + duration. */
function mp4(b: Buffer, start = 0, end = b.length, depth = 0): number | null {
  for (let p = start; p + 8 <= end; ) {
    let size = b.readUInt32BE(p);
    const type = b.toString('latin1', p + 4, p + 8);
    let hdr = 8;
    if (size === 1) {
      size = Number(b.readBigUInt64BE(p + 8));
      hdr = 16;
    } else if (size === 0) size = end - p;
    if (size < hdr || p + size > end) {
      if (type !== 'moov' && type !== 'mdat') return null;
      size = end - p;
    }
    if (type === 'moov' && depth === 0) return mp4(b, p + hdr, p + size, 1);
    if (type === 'mvhd' && depth === 1) {
      const v = b[p + hdr];
      const o = p + hdr + 4;
      const [scale, dur] =
        v === 1
          ? [b.readUInt32BE(o + 16), Number(b.readBigUInt64BE(o + 20))]
          : [b.readUInt32BE(o + 8), b.readUInt32BE(o + 12)];
      return scale > 0 ? dur / scale : null;
    }
    p += size;
  }
  return null;
}

export const MIN_SECONDS = 0.7;
// 16-bit full scale is 32768. A clip whose loudest sample is below ~-40 dBFS, or whose RMS is below ~-62 dBFS, is a dead mic.
// Calibration knobs: real speech peaks at thousands even when quiet; a quiet room's noise floor has RMS of tens.
export const SILENT_PEAK = 300;
export const SILENT_RMS = 25;

/**
 * Declared sizes must agree with the bytes we got: a WAV whose RIFF/data size claims more than was uploaded (truncated or forged),
 * or an MP4 whose first box is not a plausible `ftyp`. Size 0 / 0xFFFFFFFF = "streamed, unknown" and is accepted.
 */
export function containerConsistent(b: Buffer, kind: AudioKind): boolean {
  try {
    if (kind === 'mp4') {
      const size = b.readUInt32BE(0);
      return size >= 8 && size <= Math.min(b.length, 4096);
    }
    if (kind !== 'wav') return true;
    const unknown = (n: number) => n === 0 || n === 0xffffffff;
    const riff = b.readUInt32LE(4);
    if (!unknown(riff) && riff + 8 > b.length) return false;
    for (let p = 12; p + 8 <= b.length; ) {
      const size = b.readUInt32LE(p + 4);
      if (b.toString('latin1', p, p + 4) === 'data')
        return unknown(size) || p + 8 + size <= b.length;
      p += 8 + size + (size & 1);
    }
    return false; // no data chunk
  } catch {
    return false;
  }
}

/** Peak and RMS (0..32768 scale) of a PCM 16-bit WAV; null for anything else (compressed formats are not decoded here). */
export function pcmLevel(b: Buffer): { peak: number; rms: number } | null {
  try {
    let bits = 0;
    let fmtTag = 0;
    for (let p = 12; p + 8 <= b.length; ) {
      const id = b.toString('latin1', p, p + 4);
      const size = b.readUInt32LE(p + 4);
      if (id === 'fmt ' && p + 24 <= b.length) {
        fmtTag = b.readUInt16LE(p + 8);
        bits = b.readUInt16LE(p + 22);
      }
      if (id === 'data') {
        if (fmtTag !== 1 || bits !== 16) return null;
        const start = p + 8;
        const end =
          size === 0xffffffff || size === 0 || start + size > b.length
            ? b.length
            : start + size;
        let peak = 0;
        let sum = 0;
        let n = 0;
        for (let i = start; i + 2 <= end; i += 2, n++) {
          const v = b.readInt16LE(i);
          const a = v < 0 ? -v : v;
          if (a > peak) peak = a;
          sum += v * v;
        }
        return n ? { peak, rms: Math.sqrt(sum / n) } : { peak: 0, rms: 0 };
      }
      p += 8 + size + (size & 1);
    }
  } catch {
    /* fall through */
  }
  return null;
}
