import { claimMatches, durationSeconds, sniff } from './voice.audio';

const pad = (b: number[], n = 64) =>
  Buffer.concat([Buffer.from(b), Buffer.alloc(Math.max(0, n - b.length))]);
const ascii = (s: string) => [...Buffer.from(s, 'latin1')];

function wav(seconds: number, rate = 16000, declared = true) {
  const data = Buffer.alloc(seconds * rate * 2);
  const h = Buffer.alloc(44);
  h.write('RIFF', 0);
  h.writeUInt32LE(36 + data.length, 4);
  h.write('WAVE', 8);
  h.write('fmt ', 12);
  h.writeUInt32LE(16, 16);
  h.writeUInt16LE(1, 20);
  h.writeUInt16LE(1, 22);
  h.writeUInt32LE(rate, 24);
  h.writeUInt32LE(rate * 2, 28);
  h.writeUInt16LE(2, 32);
  h.writeUInt16LE(16, 34);
  h.write('data', 36);
  h.writeUInt32LE(declared ? data.length : 0xffffffff, 40);
  return Buffer.concat([h, data]);
}
function box(type: string, payload: Buffer) {
  const h = Buffer.alloc(8);
  h.writeUInt32BE(8 + payload.length, 0);
  h.write(type, 4);
  return Buffer.concat([h, payload]);
}
function mp4(seconds: number, v1 = false, moovLast = true) {
  const scale = 1000;
  const mvhd = Buffer.alloc(v1 ? 112 : 100);
  mvhd[0] = v1 ? 1 : 0;
  if (v1) {
    mvhd.writeUInt32BE(scale, 20);
    mvhd.writeBigUInt64BE(BigInt(seconds * scale), 24);
  } else {
    mvhd.writeUInt32BE(scale, 12);
    mvhd.writeUInt32BE(seconds * scale, 16);
  }
  const ftyp = box('ftyp', Buffer.from('M4A \0\0\0\0M4A isom'));
  const mdat = box('mdat', Buffer.alloc(100));
  const moov = box('moov', box('mvhd', mvhd));
  return Buffer.concat(moovLast ? [ftyp, mdat, moov] : [ftyp, moov, mdat]);
}

describe('sniff', () => {
  it.each([
    ['mp4', [0, 0, 0, 0x18, ...ascii('ftypM4A ')]],
    ['mp3 (ID3)', [...ascii('ID3'), 4, 0, 0, 0, 0, 0, 0, 0, 0, 0]],
    ['mp3 (frame sync)', [0xff, 0xfb, 0x90, 0x00]],
    ['aac (ADTS 0xFFF1)', [0xff, 0xf1, 0x50, 0x80]],
    ['aac (ADTS 0xFFF9)', [0xff, 0xf9, 0x50, 0x80]],
    ['ogg', ascii('OggS')],
    ['webm', [0x1a, 0x45, 0xdf, 0xa3]],
    ['wav', [...ascii('RIFF'), 1, 2, 3, 4, ...ascii('WAVE')]],
    ['flac', ascii('fLaC')],
  ])('%s', (name, bytes) => {
    const expected = name.split(' ')[0];
    expect(sniff(pad(bytes))).toBe(expected);
  });
  it.each([
    ['PNG', [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]],
    ['JPEG', [0xff, 0xd8, 0xff, 0xe0]],
    ['text', ascii('hello world, not audio')],
    ['RIFF but AVI', [...ascii('RIFF'), 0, 0, 0, 0, ...ascii('AVI ')]],
    ['PDF', ascii('%PDF-1.7')],
  ])('rejects %s', (_n, bytes) => {
    const b = pad(bytes);
    expect(sniff(b)).toBeNull();
  });
  it('too short', () => expect(sniff(Buffer.from('OggS'))).toBeNull());
});

describe('claimMatches', () => {
  it('requires bytes consistent with the claimed type', () => {
    expect(claimMatches('audio/mp4', 'mp4')).toBe(true);
    expect(claimMatches('audio/aac', 'mp4')).toBe(true);
    expect(claimMatches('audio/mpeg', 'mp3')).toBe(true);
    expect(claimMatches('audio/mpeg', 'wav')).toBe(false);
    expect(claimMatches('image/png', 'wav')).toBe(false);
    expect(claimMatches('audio/wav', 'ogg')).toBe(false);
  });
});

describe('durationSeconds', () => {
  it('wav', () => {
    expect(durationSeconds(wav(10), 'wav')).toBeCloseTo(10, 3);
    expect(durationSeconds(wav(3, 8000, false), 'wav')).toBeCloseTo(3, 3); // streamed header
  });
  it('mp4 v0/v1, moov first or last', () => {
    expect(durationSeconds(mp4(91), 'mp4')).toBe(91);
    expect(durationSeconds(mp4(200, true), 'mp4')).toBe(200);
    expect(durationSeconds(mp4(45, false, false), 'mp4')).toBe(45);
  });
  it('unknown or malformed is null, never a throw', () => {
    expect(
      durationSeconds(Buffer.from('RIFF\0\0\0\0WAVEjunkjunkjunk'), 'wav'),
    ).toBeNull();
    expect(durationSeconds(Buffer.alloc(40, 0xff), 'mp4')).toBeNull();
    expect(
      durationSeconds(pad([0, 0, 0, 0x18, ...ascii('ftypM4A ')]), 'mp4'),
    ).toBeNull();
    expect(durationSeconds(pad(ascii('ID3')), 'mp3')).toBeNull();
  });
});
