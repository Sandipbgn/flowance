import { containerConsistent, pcmLevel, SILENT_PEAK, SILENT_RMS, sniff } from './voice.audio';

/** Synthetic 16 kHz mono 16-bit WAV; `sample(i)` gives each sample. */
function wav(seconds: number, sample: (i: number) => number, opts: { riff?: number; data?: number; bits?: number; tag?: number } = {}) {
  const n = Math.round(seconds * 16000);
  const pcm = Buffer.alloc(n * 2);
  for (let i = 0; i < n; i++) pcm.writeInt16LE(Math.round(sample(i)), i * 2);
  const h = Buffer.alloc(44);
  h.write('RIFF', 0);
  h.writeUInt32LE(opts.riff ?? 36 + pcm.length, 4);
  h.write('WAVE', 8);
  h.write('fmt ', 12);
  h.writeUInt32LE(16, 16);
  h.writeUInt16LE(opts.tag ?? 1, 20);
  h.writeUInt16LE(1, 22);
  h.writeUInt32LE(16000, 24);
  h.writeUInt32LE(32000, 28);
  h.writeUInt16LE(2, 32);
  h.writeUInt16LE(opts.bits ?? 16, 34);
  h.write('data', 36);
  h.writeUInt32LE(opts.data ?? pcm.length, 40);
  return Buffer.concat([h, pcm]);
}
const tone = (amp: number) => (i: number) => amp * Math.sin((2 * Math.PI * 440 * i) / 16000);
const noise = (amp: number) => () => (Math.random() * 2 - 1) * amp;

describe('pcmLevel / silence', () => {
  it('digital silence', () => expect(pcmLevel(wav(1, () => 0))).toEqual({ peak: 0, rms: 0 }));
  it('tone: peak and rms measured', () => {
    const l = pcmLevel(wav(1, tone(10000)))!;
    expect(l.peak).toBeGreaterThan(9990);
    expect(l.rms).toBeGreaterThan(7000);
    expect(l.rms).toBeLessThan(7200);
  });
  it('a dead mic with a faint hiss is below the thresholds', () => {
    const l = pcmLevel(wav(1, noise(8)))!;
    expect(l.peak < SILENT_PEAK || l.rms < SILENT_RMS).toBe(true);
  });
  it('quiet speech-level audio is above the thresholds', () => {
    const l = pcmLevel(wav(1, tone(1500)))!;
    expect(l.peak < SILENT_PEAK || l.rms < SILENT_RMS).toBe(false);
  });
  it('a single click in silence has a peak but no energy: still silent by rms', () => {
    const l = pcmLevel(wav(2, (i) => (i === 100 ? 3000 : 0)))!;
    expect(l.rms).toBeLessThan(SILENT_RMS);
  });
  it('unknown data chunk size (streamed) uses what is there', () => {
    expect(pcmLevel(wav(1, tone(5000), { data: 0xffffffff }))!.peak).toBeGreaterThan(4900);
  });
  it.each([
    ['8-bit', { bits: 8 }],
    ['float format', { tag: 3 }],
  ])('%s is not analysed (null)', (_n, o) => expect(pcmLevel(wav(1, () => 0, o))).toBeNull());
  it('not a wav / garbage is null, never throws', () => {
    expect(pcmLevel(Buffer.alloc(10))).toBeNull();
    expect(pcmLevel(Buffer.from('RIFFxxxxWAVEfmt '))).toBeNull();
  });
});

describe('containerConsistent (declared size vs real size)', () => {
  it('well-formed wav', () => expect(containerConsistent(wav(1, tone(1000)), 'wav')).toBe(true));
  it('unknown sizes (0 / 0xFFFFFFFF) are accepted', () => {
    expect(containerConsistent(wav(1, tone(1000), { riff: 0, data: 0 }), 'wav')).toBe(true);
    expect(containerConsistent(wav(1, tone(1000), { riff: 0xffffffff, data: 0xffffffff }), 'wav')).toBe(true);
  });
  it('data chunk claims more than was uploaded', () => expect(containerConsistent(wav(1, tone(1000), { data: 999_999 }), 'wav')).toBe(false));
  it('riff size claims more than was uploaded', () => expect(containerConsistent(wav(1, tone(1000), { riff: 999_999 }), 'wav')).toBe(false));
  it('truncated upload', () => expect(containerConsistent(wav(1, tone(1000)).subarray(0, 20_000), 'wav')).toBe(false));
  it('no data chunk', () => expect(containerConsistent(Buffer.concat([wav(0, () => 0).subarray(0, 36), Buffer.alloc(8)]), 'wav')).toBe(false));
  it('mp4: plausible ftyp ok, absurd first box rejected', () => {
    const ok = Buffer.concat([Buffer.from([0, 0, 0, 0x18]), Buffer.from('ftypM4A '), Buffer.alloc(40)]);
    expect(sniff(ok)).toBe('mp4');
    expect(containerConsistent(ok, 'mp4')).toBe(true);
    const bad = Buffer.from(ok);
    bad.writeUInt32BE(0x7fffffff, 0);
    expect(containerConsistent(bad, 'mp4')).toBe(false);
  });
  it('other containers are not size-checked', () => expect(containerConsistent(Buffer.alloc(20), 'mp3')).toBe(true));
});
