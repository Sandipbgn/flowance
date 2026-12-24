import { INestApplication } from '@nestjs/common';
import { createHash, randomUUID as uuid } from 'crypto';
import { promises as fs } from 'fs';
import { join } from 'path';
import { DataSource } from 'typeorm';
import * as request from 'supertest';
import { AttachmentsMaintenance } from '../src/modules/attachments/attachments.maintenance';
import { boot, bearer, register } from './helpers';

const sha = (b: Buffer) => createHash('sha256').update(b).digest('hex');
const jpeg = (n = 600, fill = 7) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(n, fill), Buffer.from([0xff, 0xd9])]);
const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(40, 1)]);

describe('Attachments (e2e)', () => {
  let app: INestApplication;
  let ds: DataSource;
  let a: { token: string; id: string }, b: { token: string; id: string };
  const http = () => request(app.getHttpServer());
  const today = new Date().toISOString().slice(0, 10);
  const push = async (t: string, ops: object[]) => (await http().post('/sync/push').set(bearer(t)).send({ ops }).expect(200)).body;
  const up = (entity: string, id: string, data: object) => ({ opId: uuid(), entity, op: 'upsert', id, data });
  const del = (entity: string, id: string) => ({ opId: uuid(), entity, op: 'delete', id });
  const expense = async (t: string) => {
    const id = uuid();
    const r = await push(t, [up('expense', id, { amount: 5, description: 'x', category: 'food', date: today })]);
    expect(r.results[0].status).toBe('applied');
    return id;
  };
  const meta = (ownerId: string, data: Buffer, mime = 'image/jpeg', ownerType = 'expense') => ({ ownerType, ownerId, mime, size: data.length, sha256: sha(data) });
  const pushMeta = async (t: string, ownerId: string, data: Buffer, mime?: string) => {
    const id = uuid();
    const r = await push(t, [up('attachment', id, meta(ownerId, data, mime))]);
    return { id, result: r.results[0] };
  };
  const upload = (t: string, id: string, data: Buffer) => http().post(`/attachments/${id}`).set(bearer(t)).set('Content-Type', 'application/octet-stream').send(data);
  const pull = async (t: string) => (await http().get('/sync/pull').query({ since: 0 }).set(bearer(t)).expect(200)).body;

  beforeAll(async () => {
    app = await boot();
    ds = app.get(DataSource);
    a = await register(app, 'ata');
    b = await register(app, 'atb');
  });
  afterAll(async () => {
    await app.close();
    await fs.rm(require('../src/config/environment.config').environment.uploadDir, { recursive: true, force: true });
  });

  it('metadata via sync, upload, download with safe headers, pull shows uploaded', async () => {
    const owner = await expense(a.token);
    const data = jpeg();
    const { id, result } = await pushMeta(a.token, owner, data);
    expect(result).toMatchObject({ status: 'applied', record: { id, ownerId: owner, mime: 'image/jpeg', uploaded: false } });
    expect(result.record.storedName).toBeUndefined();
    await http().get(`/attachments/${id}/file`).set(bearer(a.token)).expect(404); // metadata only, no bytes yet

    const res = await upload(a.token, id, data).expect(201);
    expect(res.body).toMatchObject({ id, uploaded: true });
    expect(res.body.storedName).toBeUndefined();

    const file = await http().get(`/attachments/${id}/file`).set(bearer(a.token)).buffer(true).parse((r, cb) => { const c: Buffer[] = []; r.on('data', (d) => c.push(d)); r.on('end', () => cb(null, Buffer.concat(c))); }).expect(200);
    expect(file.body.equals(data)).toBe(true);
    expect(file.headers['content-type']).toBe('image/jpeg');
    expect(file.headers['x-content-type-options']).toBe('nosniff');
    expect(file.headers['cache-control']).toBe('private, no-store');

    const p = await pull(a.token);
    const ch = p.changes.find((c) => c.entity === 'attachment' && c.id === id);
    expect(ch.data).toMatchObject({ uploaded: true, size: data.length, sha256: sha(data), ownerType: 'expense' });
    expect(ch.data.storedName).toBeUndefined();
    // file on disk under a server-generated name
    const row = await ds.query(`SELECT "storedName" FROM attachments WHERE id = $1`, [id]);
    expect((await fs.readdir(join(require('../src/config/environment.config').environment.uploadDir, a.id))).includes(`${row[0].storedName}.bin`)).toBe(true);
  });

  it('duplicate upload is idempotent; different bytes for an uploaded id is 409', async () => {
    const owner = await expense(a.token);
    const data = jpeg(300);
    const { id } = await pushMeta(a.token, owner, data);
    await upload(a.token, id, data).expect(201);
    await upload(a.token, id, data).expect(200);
    await upload(a.token, id, jpeg(300, 9)).expect(409);
    // re-pushing the same metadata (same id) changes nothing
    const again = await push(a.token, [up('attachment', id, meta(owner, data))]);
    expect(again.results[0].status).toBe('applied');
    expect(again.results[0].record.uploaded).toBe(true);
  });

  it('rejects content that is not an allowed image (magic bytes), even with a lying mime', async () => {
    const owner = await expense(a.token);
    const html = Buffer.from('<html><script>alert(1)</script></html>');
    const { id } = await pushMeta(a.token, owner, html, 'image/jpeg'); // metadata alone is just claims
    await upload(a.token, id, html).expect(415);
    const gif = Buffer.from('GIF89a' + 'x'.repeat(30));
    const g = await pushMeta(a.token, owner, gif, 'image/png');
    await upload(a.token, g.id, gif).expect(415);
    // real png declared as jpeg
    const m = await pushMeta(a.token, owner, png, 'image/jpeg');
    await upload(a.token, m.id, png).expect(422);
    // wrong bytes (same size, other content)
    const d = jpeg(100);
    const w = await pushMeta(a.token, owner, d);
    await upload(a.token, w.id, jpeg(100, 8)).expect(422);
    // sha header that disagrees
    await http().post(`/attachments/${w.id}`).set(bearer(a.token)).set('X-Content-SHA256', 'a'.repeat(64)).send(d).expect(422);
    const row = await ds.query(`SELECT uploaded FROM attachments WHERE id = $1`, [w.id]);
    expect(row[0].uploaded).toBe(false);
  });

  it('size limits: >5MB metadata is rejected; a body larger than declared is 413', async () => {
    const owner = await expense(a.token);
    const r = await push(a.token, [up('attachment', uuid(), { ...meta(owner, jpeg()), size: 5 * 1024 * 1024 + 1 })]);
    expect(r.results[0]).toMatchObject({ status: 'rejected', error: { code: 'VALIDATION' } });
    const small = jpeg(100);
    const { id } = await pushMeta(a.token, owner, small);
    await upload(a.token, id, jpeg(5000)).expect(413);
    await upload(a.token, id, jpeg(50)).expect(422); // smaller than declared
  });

  it('max 5 per transaction and the owner must be yours', async () => {
    const owner = await expense(a.token);
    for (let i = 0; i < 5; i++) expect((await pushMeta(a.token, owner, jpeg(100 + i))).result.status).toBe('applied');
    expect((await pushMeta(a.token, owner, jpeg(200))).result).toMatchObject({ status: 'rejected', error: { code: 'LIMIT_REACHED' } });
    expect((await pushMeta(a.token, uuid(), jpeg(10))).result).toMatchObject({ status: 'rejected', error: { code: 'UNKNOWN_OWNER' } });
    const bOwner = await expense(b.token);
    expect((await pushMeta(a.token, bOwner, jpeg(10))).result).toMatchObject({ status: 'rejected', error: { code: 'UNKNOWN_OWNER' } });
  });

  it("another user's attachment is 404 for upload, download and delete", async () => {
    const owner = await expense(a.token);
    const data = jpeg(80);
    const { id } = await pushMeta(a.token, owner, data);
    await upload(a.token, id, data).expect(201);
    await upload(b.token, id, data).expect(404);
    await http().get(`/attachments/${id}/file`).set(bearer(b.token)).expect(404);
    await http().delete(`/attachments/${id}`).set(bearer(b.token)).expect(404);
    await http().get(`/attachments/${id}/file`).expect(401);
    // b cannot see it in sync either, nor take its id
    expect((await pull(b.token)).changes.some((c) => c.id === id)).toBe(false);
    const bOwner = await expense(b.token);
    expect((await push(b.token, [up('attachment', id, meta(bOwner, data))])).results[0]).toMatchObject({ status: 'rejected', error: { code: 'ID_TAKEN' } });
    await http().get(`/attachments/${id}/file`).set(bearer(a.token)).expect(200);
  });

  it('DELETE removes the row and the file and leaves a tombstone', async () => {
    const owner = await expense(a.token);
    const data = jpeg(90);
    const { id } = await pushMeta(a.token, owner, data);
    await upload(a.token, id, data).expect(201);
    const [{ storedName }] = await ds.query(`SELECT "storedName" FROM attachments WHERE id = $1`, [id]);
    const path = join(require('../src/config/environment.config').environment.uploadDir, a.id, `${storedName}.bin`);
    await fs.access(path);
    await http().delete(`/attachments/${id}`).set(bearer(a.token)).expect(204);
    await expect(fs.access(path)).rejects.toBeTruthy();
    await http().get(`/attachments/${id}/file`).set(bearer(a.token)).expect(404);
    const p = await pull(a.token);
    expect(p.changes.find((c) => c.id === id)).toMatchObject({ entity: 'attachment', deleted: true });
    // re-creating a deleted id: the delete wins
    expect((await push(a.token, [up('attachment', id, meta(owner, data))])).results[0]).toMatchObject({ status: 'rejected', error: { code: 'DELETED' } });
  });

  it('sync delete of an attachment, and deleting the transaction cascades (tombstones + sweep removes the files)', async () => {
    const owner = await expense(a.token);
    const d1 = jpeg(70), d2 = jpeg(71);
    const x = await pushMeta(a.token, owner, d1), y = await pushMeta(a.token, owner, d2);
    await upload(a.token, x.id, d1).expect(201);
    await upload(a.token, y.id, d2).expect(201);
    expect((await push(a.token, [del('attachment', x.id)])).results[0].status).toBe('applied');
    expect((await ds.query(`SELECT 1 FROM attachments WHERE id = $1`, [x.id])).length).toBe(0);
    // delete the owner through sync: y goes with it
    expect((await push(a.token, [del('expense', owner)])).results[0].status).toBe('applied');
    expect((await ds.query(`SELECT 1 FROM attachments WHERE id = $1`, [y.id])).length).toBe(0);
    const p = await pull(a.token);
    expect(p.changes.find((c) => c.id === y.id)).toMatchObject({ entity: 'attachment', deleted: true });
    await http().get(`/attachments/${y.id}/file`).set(bearer(a.token)).expect(404);
    // files of x (sync delete) and y (cascade) are orphans now; the sweep removes them (grace 0 for the test)
    const removed = await app.get(AttachmentsMaintenance).sweep(Date.now() + 1000, 0);
    expect(removed).toBeGreaterThanOrEqual(2);
  });

  it('REST delete of the expense also cascades', async () => {
    const owner = await expense(a.token);
    const { id } = await pushMeta(a.token, owner, jpeg(33));
    await http().delete(`/expenses/${owner}`).set(bearer(a.token)).expect(204);
    expect((await ds.query(`SELECT 1 FROM attachments WHERE id = $1`, [id])).length).toBe(0);
  });

  it('sweep keeps files that have a row and recent files', async () => {
    const owner = await expense(a.token);
    const d = jpeg(55);
    const { id } = await pushMeta(a.token, owner, d);
    await upload(a.token, id, d).expect(201);
    await app.get(AttachmentsMaintenance).sweep(Date.now() + 10_000, 0);
    await http().get(`/attachments/${id}/file`).set(bearer(a.token)).expect(200);
  });
});
