import { INestApplication } from '@nestjs/common';
import { randomUUID as uuid } from 'crypto';
import { DataSource } from 'typeorm';
import * as request from 'supertest';
import { SyncMaintenance } from '../src/modules/sync/sync.maintenance';
import { boot, bearer, register } from './helpers';

describe('Offline sync: /sync/pull + /sync/push (e2e)', () => {
  let app: INestApplication;
  let ds: DataSource;
  let a: { token: string; id: string }, b: { token: string; id: string };
  const http = () => request(app.getHttpServer());
  const today = new Date().toISOString().slice(0, 10);

  const up = (entity: string, id: string, data: object, opId = uuid()) => ({ opId, entity, op: 'upsert', id, data });
  const del = (entity: string, id: string, opId = uuid()) => ({ opId, entity, op: 'delete', id });
  const push = async (t: string, ops: object[]) => (await http().post('/sync/push').set(bearer(t)).send({ ops }).expect(200)).body;
  const pull = async (t: string, since = 0, limit?: number) =>
    (await http().get('/sync/pull').query({ since, ...(limit ? { limit } : {}) }).set(bearer(t)).expect(200)).body;
  const pullAll = async (t: string, since = 0, limit = 500) => {
    const out: any[] = [];
    for (;;) {
      const p = await pull(t, since, limit);
      out.push(...p.changes);
      since = p.rev;
      if (!p.hasMore) return { changes: out, rev: p.rev };
    }
  };
  const exp = (accountId?: string, amount = 10) => ({ amount, description: 'd', category: 'food', date: today, ...(accountId ? { accountId } : {}) });
  const acc = (name: string) => ({ name, type: 'bank', openingBalance: 5 });

  beforeAll(async () => {
    app = await boot();
    ds = app.get(DataSource);
    a = await register(app, 'sya');
    b = await register(app, 'syb');
  });
  afterAll(() => app.close());

  it('push creates all 8 entity kinds, pull from 0 returns them in rev order with REST-shaped data', async () => {
    const u = await register(app, 'all');
    const [acc1, acc2, exp1, inc1, tr1, bud1, goal1, cat1, pm1] = Array.from({ length: 9 }, uuid);
    const res = await push(u.token, [
      up('account', acc1, acc('Main')),
      up('account', acc2, acc('Second')),
      up('category', cat1, { name: 'Pets', type: 'expense' }),
      up('paymentMethod', pm1, { name: 'Crypto' }),
      up('expense', exp1, { ...exp(acc1, 12.5), category: 'pets', paymentMethod: 'crypto' }),
      up('income', inc1, { amount: 100, description: 'pay', category: 'salary', date: today, accountId: acc1 }),
      up('transfer', tr1, { fromAccountId: acc1, toAccountId: acc2, amount: 3, date: today }),
      up('budget', bud1, { amount: 300, category: 'food', month: 3, year: 2030 }),
      up('goal', goal1, { name: 'Bike', targetAmount: 500, currentAmount: 20, targetDate: `${today}T00:00:00.000Z`, iconName: 'bike' }),
    ]);
    expect(res.results.map((r) => r.status)).toEqual(Array(9).fill('applied'));
    const revs = res.results.map((r) => r.rev);
    expect(revs).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9]);
    expect(res.rev).toBe(9);
    expect(res.results[4].record).toMatchObject({ id: exp1, amount: 12.5, date: today, accountId: acc1, rev: 5 });

    const p = await pull(u.token);
    expect(p).toMatchObject({ rev: 9, hasMore: false, resetRequired: false });
    expect(p.changes.map((c) => c.entity)).toEqual(['account', 'account', 'category', 'paymentMethod', 'expense', 'income', 'transfer', 'budget', 'goal']);
    expect(p.changes.map((c) => c.rev)).toEqual(revs);
    const byId = Object.fromEntries(p.changes.map((c) => [c.id, c]));
    expect(byId[goal1]).toMatchObject({ deleted: false, data: { name: 'Bike', targetAmount: 500, currentAmount: 20, targetDate: today, iconName: 'bike' } });
    expect(byId[bud1].data).toMatchObject({ amount: 300, startDate: '2030-03-01', endDate: '2030-03-31' });
    expect(byId[tr1].data).toMatchObject({ amount: 3, fromAccountId: acc1 });
    expect(byId[acc1].data).toMatchObject({ name: 'Main', openingBalance: 5, archived: false });
    expect(byId[cat1].data).toMatchObject({ name: 'pets', type: 'expense' });
    // same data through REST
    const rest = (await http().get(`/expenses/${exp1}`).set(bearer(u.token)).expect(200)).body;
    expect(byId[exp1].data).toEqual(rest);
    // defaults are not synced
    expect(p.changes.filter((c) => c.entity === 'category').length).toBe(1);
  });

  it('incremental pull returns only what changed; rest-created rows are stamped too', async () => {
    const u = await register(app, 'inc');
    const e1 = uuid();
    await push(u.token, [up('expense', e1, exp())]);
    const first = await pull(u.token);
    expect(first.changes).toHaveLength(1);
    const same = await pull(u.token, first.rev);
    expect(same).toMatchObject({ changes: [], hasMore: false, rev: first.rev });
    const rest = (await http().post('/expenses').set(bearer(u.token)).send(exp()).expect(201)).body;
    await http().put(`/expenses/${e1}`).set(bearer(u.token)).send({ amount: 99 }).expect(200);
    const inc = await pull(u.token, first.rev);
    expect(inc.changes.map((c) => c.id)).toEqual([rest.id, e1]);
    expect(inc.changes[1].data.amount).toBe(99);
    expect(inc.rev).toBe(inc.changes[1].rev);
    // a no-op update does not bump rev
    await http().put(`/expenses/${e1}`).set(bearer(u.token)).send({ amount: 99 }).expect(200);
    expect((await pull(u.token, inc.rev)).changes).toHaveLength(0);
  });

  it('limit=2 paginates with hasMore and a cursor that never repeats or skips', async () => {
    const u = await register(app, 'pg');
    const ids = Array.from({ length: 5 }, uuid);
    await push(u.token, ids.map((id) => up('expense', id, exp())));
    const p1 = await pull(u.token, 0, 2);
    expect(p1).toMatchObject({ hasMore: true, rev: 2 });
    expect(p1.changes.map((c) => c.id)).toEqual(ids.slice(0, 2));
    const p2 = await pull(u.token, p1.rev, 2);
    expect(p2.changes.map((c) => c.id)).toEqual(ids.slice(2, 4));
    const p3 = await pull(u.token, p2.rev, 2);
    expect(p3).toMatchObject({ hasMore: false, rev: 5 });
    expect(p3.changes.map((c) => c.id)).toEqual(ids.slice(4));
    expect((await pull(u.token, 0, 5)).hasMore).toBe(false);
    await http().get('/sync/pull?limit=501').set(bearer(u.token)).expect(400);
    await http().get('/sync/pull?since=-1').set(bearer(u.token)).expect(400);
    await http().get('/sync/pull?since=abc').set(bearer(u.token)).expect(400);
  });

  it('tombstones: REST delete and push delete (all entity kinds), delete of absent is applied', async () => {
    const u = await register(app, 'tomb');
    const [e1, e2, g1, ac] = Array.from({ length: 4 }, uuid);
    await push(u.token, [up('expense', e1, exp()), up('expense', e2, exp()), up('goal', g1, { name: 'G', targetAmount: 1, targetDate: today }), up('account', ac, acc('Tmp'))]);
    const cursor = (await pull(u.token)).rev;
    await http().delete(`/expenses/${e1}`).set(bearer(u.token)).expect(204);
    const cat = (await http().post('/categories').set(bearer(u.token)).send({ name: 'Temp', type: 'expense' }).expect(201)).body;
    await http().delete(`/categories/${cat.id}`).set(bearer(u.token)).expect(204);
    const r = await push(u.token, [del('expense', e2), del('goal', g1), del('account', ac), del('expense', uuid())]);
    expect(r.results.map((x) => x.status)).toEqual(['applied', 'applied', 'applied', 'applied']);
    expect(r.results[3].rev).toBeUndefined();
    const p = await pull(u.token, cursor);
    expect(p.changes.map((c) => [c.entity, c.id, c.deleted])).toEqual([
      ['expense', e1, true], ['category', cat.id, true], ['expense', e2, true], ['goal', g1, true], ['account', ac, true],
    ]);
    expect(p.changes.every((c) => c.data === undefined)).toBe(true);
    expect((await pull(u.token)).changes.filter((c) => !c.deleted)).toHaveLength(0);
    expect(r.results[0].rev).toBe(p.changes[2].rev); // result rev = tombstone rev
  });

  it('LWW by arrival: the later push wins and each response carries the winning record', async () => {
    const u = await register(app, 'lww');
    const id = uuid();
    await push(u.token, [up('expense', id, exp(undefined, 1))]);
    const devA = await push(u.token, [up('expense', id, exp(undefined, 2))]);
    const devB = await push(u.token, [up('expense', id, { ...exp(undefined, 3), note: 'from B' })]);
    expect(devA.results[0].record.amount).toBe(2);
    expect(devB.results[0].record).toMatchObject({ amount: 3, note: 'from B' });
    expect(devB.results[0].rev).toBeGreaterThan(devA.results[0].rev);
    expect((await pull(u.token)).changes[0].data).toMatchObject({ amount: 3, note: 'from B' });
  });

  it('account snapshots carry `archived` (the mobile client always sends it), on create and on replace', async () => {
    const u = await register(app, 'arch');
    const ac = uuid();
    const r = await push(u.token, [up('account', ac, { ...acc('Arch'), archived: false }), up('account', ac, { ...acc('Arch'), archived: true })]);
    expect(r.results.map((x) => x.status)).toEqual(['applied', 'applied']);
    expect(r.results[1].record).toMatchObject({ archived: true });
  });

  it('upsert of an existing row is a full replace: null or absent optional fields clear', async () => {
    const u = await register(app, 'full');
    const ac = uuid(), id = uuid();
    await push(u.token, [up('account', ac, acc('Full')), up('expense', id, { ...exp(ac), note: 'n', tags: 't', paymentMethod: 'cash' })]);
    const r = await push(u.token, [up('expense', id, { amount: 11, description: 'd', category: 'food', date: today, note: null, accountId: null, tags: null, paymentMethod: null })]);
    expect(r.results[0].record).toMatchObject({ amount: 11, note: null, accountId: null, tags: null, paymentMethod: null });
    const r2 = await push(u.token, [up('expense', id, { ...exp(ac), note: 'again' }), up('expense', id, exp())]); // absent fields clear too
    expect(r2.results[0].record).toMatchObject({ note: 'again', accountId: ac });
    expect(r2.results[1].record).toMatchObject({ note: null, accountId: null });
    expect(r2.results[1].record.id).toBe(id);
  });

  it('duplicate opId replays the original result and does not re-apply over later edits', async () => {
    const u = await register(app, 'dup');
    const id = uuid(), op1 = up('expense', id, exp(undefined, 5));
    const r1 = await push(u.token, [op1]);
    await push(u.token, [up('expense', id, exp(undefined, 6))]); // another device edits meanwhile
    const r2 = await push(u.token, [op1]); // lost response → retry
    expect(r2.results[0]).toMatchObject({ opId: op1.opId, status: 'duplicate', rev: r1.results[0].rev });
    expect(r2.results[0].record.amount).toBe(5);
    expect((await pull(u.token)).changes[0].data.amount).toBe(6);
    const d = del('expense', id);
    await push(u.token, [d]);
    expect((await push(u.token, [d])).results[0].status).toBe('duplicate');
    // same batch twice at once: exactly one applied
    const op = up('expense', uuid(), exp());
    const [x, y] = await Promise.all([push(u.token, [op]), push(u.token, [op])]);
    expect([x.results[0].status, y.results[0].status].sort()).toEqual(['applied', 'duplicate']);
  });

  it('two users: no cross reads, ID_TAKEN on another user’s id, delete cannot touch it, nothing leaks', async () => {
    const id = uuid(), accId = uuid();
    await push(a.token, [up('expense', id, exp()), up('account', accId, acc('Mine'))]);
    expect((await pull(b.token)).changes).toHaveLength(0);
    const r = await push(b.token, [up('expense', id, exp(undefined, 1)), up('expense', id, exp(undefined, 7)), up('account', accId, acc('Theirs')), del('expense', id), up('expense', uuid(), exp(accId))]);
    expect(r.results.map((x) => x.error?.code ?? x.status)).toEqual(['ID_TAKEN', 'ID_TAKEN', 'ID_TAKEN', 'applied', 'UNKNOWN_ACCOUNT']);
    expect(JSON.stringify(r)).not.toContain(a.id);
    const mine = (await pull(a.token)).changes;
    expect(mine.find((c) => c.id === id)).toMatchObject({ deleted: false, data: { amount: 10 } });
    expect((await pull(b.token)).changes).toHaveLength(0);
    await http().get(`/expenses/${id}`).set(bearer(b.token)).expect(404);
  });

  it('ops are ordered and independent: parent then child applies, a bad reference is rejected without aborting the batch', async () => {
    const u = await register(app, 'ord');
    const ac = uuid(), e1 = uuid(), e2 = uuid(), e3 = uuid();
    const r = await push(u.token, [up('account', ac, acc('Parent')), up('expense', e1, exp(ac)), up('expense', e2, exp(uuid())), up('expense', e3, exp())]);
    expect(r.results.map((x) => x.status)).toEqual(['applied', 'applied', 'rejected', 'applied']);
    expect(r.results[2].error).toMatchObject({ code: 'UNKNOWN_ACCOUNT' });
    const p = await pull(u.token);
    expect(p.changes.map((c) => c.id)).toEqual([ac, e1, e3]);
    // child before parent in one batch is rejected (FIFO is the client's job); once the parent exists it applies
    const ac2 = uuid(), e4 = uuid();
    const r2 = await push(u.token, [up('expense', e4, exp(ac2)), up('account', ac2, acc('Late'))]);
    expect(r2.results.map((x) => x.status)).toEqual(['rejected', 'applied']);
    expect((await push(u.token, [up('expense', e4, exp(ac2))])).results[0].status).toBe('applied');
  });

  it('business rules and validation come back as rejected with a code, same DTO rules as REST', async () => {
    const u = await register(app, 'val');
    const ac = uuid(), e1 = uuid();
    await push(u.token, [up('account', ac, acc('Dup')), up('expense', e1, exp(ac))]);
    const r = await push(u.token, [
      up('account', uuid(), acc('dup')), // NAME_TAKEN
      del('account', ac), // ACCOUNT_HAS_HISTORY
      up('expense', uuid(), { ...exp(), amount: -5 }), // VALIDATION
      up('expense', uuid(), { ...exp(), amount: 1.234 }),
      up('expense', uuid(), { ...exp(), bogus: 1 }), // forbidNonWhitelisted
      up('expense', uuid(), { ...exp(), category: 'nope' }),
      up('expense', uuid(), { ...exp(), date: 'yesterday' }),
      up('goal', uuid(), { name: 'x'.repeat(41), targetAmount: 1, targetDate: today }),
      up('transfer', uuid(), { fromAccountId: ac, toAccountId: ac, amount: 1, date: today }),
      up('budget', uuid(), { amount: 1 }),
      up('expense', uuid(), 'string' as any),
      up('expense', e1, { ...exp(), id: uuid() }), // data.id != id
      { opId: 'not-a-uuid', entity: 'expense', op: 'upsert', id: uuid(), data: exp() },
      { opId: uuid(), entity: 'bogus', op: 'upsert', id: uuid(), data: exp() },
      { opId: uuid(), entity: 'expense', op: 'upsert', id: 'nope', data: exp() },
      { opId: uuid(), entity: 'expense', op: 'upsert', id: uuid() }, // no data
    ]);
    expect(r.results.map((x) => x.status)).toEqual(Array(16).fill('rejected'));
    expect(r.results.map((x) => x.error.code)).toEqual([
      'NAME_TAKEN', 'ACCOUNT_HAS_HISTORY', 'VALIDATION', 'VALIDATION', 'VALIDATION', 'VALIDATION', 'VALIDATION', 'VALIDATION',
      'VALIDATION', 'VALIDATION', 'VALIDATION', 'VALIDATION', 'VALIDATION', 'VALIDATION', 'VALIDATION', 'VALIDATION',
    ]);
    expect(r.results.every((x) => typeof x.error.message === 'string' && x.error.message.length > 0)).toBe(true);
    // budget with same category+period under another id
    const b1 = uuid();
    await push(u.token, [up('budget', b1, { amount: 5, category: 'food', month: 4, year: 2031 })]);
    const pb = await push(u.token, [up('budget', uuid(), { amount: 6, category: 'food', month: 4, year: 2031 })]);
    expect(pb.results[0].error.code).toBe('PERIOD_TAKEN');
    expect((await pull(u.token)).changes.filter((c) => c.entity === 'budget')).toHaveLength(1);
    // rejected ops are not remembered: the same opId can be retried after fixing the cause
    const op = up('expense', uuid(), exp(uuid()));
    expect((await push(u.token, [op])).results[0].status).toBe('rejected');
    const fixed = { ...op, data: exp() };
    expect((await push(u.token, [fixed])).results[0].status).toBe('applied');
    // envelope
    await http().post('/sync/push').set(bearer(u.token)).send({ ops: Array.from({ length: 101 }, () => del('expense', uuid())) }).expect(400);
    await http().post('/sync/push').set(bearer(u.token)).send({}).expect(400);
    await http().post('/sync/push').send({ ops: [] }).expect(401);
    await http().get('/sync/pull').expect(401);
    expect((await push(u.token, Array.from({ length: 100 }, () => del('expense', uuid())))).results).toHaveLength(100);
  });

  it('delete wins over edit: an upsert for a tombstoned id is rejected DELETED, at any later time', async () => {
    const u = await register(app, 'dve');
    const id = uuid();
    await push(u.token, [up('expense', id, exp())]);
    await http().delete(`/expenses/${id}`).set(bearer(u.token)).expect(204); // device 1 deletes via REST
    const r = await push(u.token, [up('expense', id, exp(undefined, 77))]); // device 2's offline edit
    expect(r.results[0]).toMatchObject({ status: 'rejected', error: { code: 'DELETED' } });
    expect((await push(u.token, [up('expense', id, exp())])).results[0].error.code).toBe('DELETED');
    expect((await pull(u.token)).changes.filter((c) => !c.deleted)).toHaveLength(0);
  });

  it('catalog rows: re-upsert of identical data is a no-op, own names unique, caps apply', async () => {
    const u = await register(app, 'cat');
    const c1 = uuid();
    const r1 = await push(u.token, [up('category', c1, { name: 'Gym', type: 'expense' })]);
    const r2 = await push(u.token, [up('category', c1, { name: 'Gym', type: 'expense' }), up('category', uuid(), { name: 'gym', type: 'expense' })]);
    expect(r2.results[0]).toMatchObject({ status: 'applied', rev: r1.results[0].rev });
    expect(r2.results[1].error.code).toBe('NAME_TAKEN');
    expect(r2.rev).toBe(r1.rev);
    for (let i = 0; i < 50; i++) await push(u.token, [up('account', uuid(), acc(`A${i}`))]);
    expect((await push(u.token, [up('account', uuid(), acc('one too many'))])).results[0].error.code).toBe('LIMIT_REACHED');
  });

  it('categories: sortOrder syncs, a row can shadow a default, rename is locked while used, old clients without sortOrder work', async () => {
    const u = await register(app, 'ord');
    const [food, pets, legacy] = [uuid(), uuid(), uuid()];
    const r = await push(u.token, [
      up('category', food, { name: 'Food', type: 'expense', sortOrder: 2 }), // shadows the default 'food'
      up('category', pets, { name: 'Pets', type: 'expense', sortOrder: 1 }),
      up('category', legacy, { name: 'Legacy', type: 'expense' }), // no sortOrder at all
    ]);
    expect(r.results.map((x) => x.status)).toEqual(['applied', 'applied', 'applied']);
    expect(r.results[0].record).toMatchObject({ name: 'food', sortOrder: 2 });
    expect(r.results[2].record).toMatchObject({ sortOrder: 0 });
    // the shadowed default is not listed twice, and the user's order wins
    const list = (await http().get('/categories?type=expense').set(bearer(u.token)).expect(200)).body;
    expect(list.filter((c) => c.name === 'food')).toHaveLength(1);
    const order = list.map((c) => c.name);
    expect(order.indexOf('pets')).toBeLessThan(order.indexOf('food')); // sortOrder 1 before 2
    expect(order).toContain('legacy');
    expect(list.find((c) => c.name === 'food').id).toBe(food);
    // reorder = upsert of the full snapshot with a new sortOrder
    const re = await push(u.token, [up('category', pets, { name: 'Pets', type: 'expense', sortOrder: 5 })]);
    expect(re.results[0]).toMatchObject({ status: 'applied', record: { sortOrder: 5 } });
    expect((await pull(u.token, 0)).changes.find((c) => c.id === pets).data.sortOrder).toBe(5);
    // a used name cannot be renamed; an unused one can
    await push(u.token, [up('expense', uuid(), { ...exp(), category: 'pets' })]);
    const lock = await push(u.token, [up('category', pets, { name: 'Animals', type: 'expense', sortOrder: 5 })]);
    expect(lock.results[0].error.code).toBe('CATEGORY_IN_USE');
    const ok = await push(u.token, [up('category', legacy, { name: 'Renamed', type: 'expense', sortOrder: 3 })]);
    expect(ok.results[0]).toMatchObject({ status: 'applied', record: { name: 'renamed', sortOrder: 3 } });
    // an account name is accepted as the payment method
    await push(u.token, [up('account', uuid(), acc('eSewa'))]);
    const pm = await push(u.token, [up('expense', uuid(), { ...exp(), paymentMethod: 'esewa' }), up('expense', uuid(), { ...exp(), paymentMethod: 'nowhere' })]);
    expect(pm.results[0].status).toBe('applied');
    expect(pm.results[1].error.code).toBeDefined();
    // REST patch
    await http().patch(`/categories/${pets}`).set(bearer(u.token)).send({ sortOrder: 9 }).expect(200);
    await http().patch(`/categories/${uuid()}`).set(bearer(u.token)).send({ sortOrder: 9 }).expect(404);
  });

  it('goals REST: CRUD, validation, client id, idempotent POST, userId scoping, tombstone', async () => {
    const u = await register(app, 'goal');
    const id = uuid(), key = uuid();
    const body = { id, name: ' Car ', targetAmount: 1000, targetDate: today, description: 'x' };
    const c1 = await http().post('/goals').set(bearer(u.token)).set('Idempotency-Key', key).send(body).expect(201);
    const c2 = await http().post('/goals').set(bearer(u.token)).set('Idempotency-Key', key).send(body).expect(201);
    expect(c2.headers['idempotent-replayed']).toBe('true');
    expect(c1.body).toMatchObject({ id, name: 'Car', targetAmount: 1000, currentAmount: 0, targetDate: today });
    await http().post('/goals').set(bearer(u.token)).send({ ...body, id: uuid(), name: 'car' }).expect(409);
    await http().post('/goals').set(bearer(u.token)).send({ name: 'z', targetAmount: 0, targetDate: today }).expect(400);
    await http().post('/goals').set(bearer(u.token)).send({ name: 'z', targetAmount: 1, targetDate: 'x' }).expect(400);
    await http().post('/goals').set(bearer(u.token)).send({ name: 'z', targetAmount: 1, targetDate: today, evil: 1 }).expect(400);
    expect((await http().put(`/goals/${id}`).set(bearer(u.token)).send({ currentAmount: 250.5 }).expect(200)).body.currentAmount).toBe(250.5);
    expect((await http().get('/goals').set(bearer(u.token)).expect(200)).body).toHaveLength(1);
    await http().get(`/goals/${id}`).set(bearer(a.token)).expect(404);
    await http().put(`/goals/${id}`).set(bearer(a.token)).send({ name: 'hack' }).expect(404);
    await http().delete(`/goals/${id}`).set(bearer(a.token)).expect(404);
    await http().delete(`/goals/${id}`).set(bearer(u.token)).expect(204);
    expect((await pull(u.token)).changes.map((c) => [c.entity, c.deleted])).toEqual([['goal', true]]);
  });

  it('cursor never skips: 20 parallel writers + a concurrent puller see exactly the union of all rows', async () => {
    const u = await register(app, 'par');
    const ids = Array.from({ length: 20 }, uuid);
    let done = false;
    const seen = new Map<string, number>();
    const puller = (async () => {
      let since = 0;
      while (true) {
        const finishing = done; // one full pass after the writers finished
        const p = await pull(u.token, since, 3);
        for (const c of p.changes) {
          expect(c.rev).toBeGreaterThan(since);
          seen.set(c.id, c.rev);
          since = c.rev;
        }
        if (!p.hasMore) since = Math.max(since, p.rev);
        if (finishing && !p.hasMore) return;
      }
    })();
    await Promise.all(
      ids.map((id, i) =>
        i % 2
          ? http().post('/sync/push').set(bearer(u.token)).send({ ops: [up('expense', id, exp(undefined, i + 1))] }).expect(200)
          : http().post('/expenses').set(bearer(u.token)).send({ ...exp(undefined, i + 1), id }).expect(201),
      ),
    );
    done = true;
    await puller;
    const all = await pullAll(u.token);
    expect(all.changes.map((c) => c.id).sort()).toEqual([...ids].sort());
    expect(new Set(all.changes.map((c) => c.rev)).size).toBe(20);
    expect(all.changes.map((c) => c.rev)).toEqual([...all.changes.map((c) => c.rev)].sort((x, y) => x - y));
    expect([...seen.keys()].sort()).toEqual([...ids].sort());
    // contiguous 1..20: the counter assigned each write exactly once
    expect(all.changes.map((c) => c.rev)).toEqual(Array.from({ length: 20 }, (_, i) => i + 1));
  });

  it('parallel edits of one id never lose the rev ordering (every committed rev ≥ cursor is visible)', async () => {
    const u = await register(app, 'par2');
    const id = uuid();
    await push(u.token, [up('expense', id, exp())]);
    await Promise.all(Array.from({ length: 10 }, (_, i) => push(u.token, [up('expense', id, exp(undefined, i + 1))])));
    const p = await pull(u.token);
    expect(p.changes).toHaveLength(1);
    expect(p.changes[0].rev).toBe(p.rev);
    expect(p.rev).toBeGreaterThanOrEqual(2);
  });

  it('resetRequired: cursor below the purge horizon or ahead of the server; since=0 is always fine', async () => {
    const u = await register(app, 'rst');
    const [e1, e2] = [uuid(), uuid()];
    await push(u.token, [up('expense', e1, exp()), up('expense', e2, exp())]); // rev 1,2
    const old = (await pull(u.token)).rev;
    await http().delete(`/expenses/${e1}`).set(bearer(u.token)).expect(204); // tombstone rev 3
    const mid = (await pull(u.token, old)).rev;
    await http().delete(`/expenses/${e2}`).set(bearer(u.token)).expect(204); // tombstone rev 4
    // age the first tombstone beyond 90 days and purge
    await ds.query(`UPDATE sync_tombstones SET "createdAt" = now() - interval '91 days' WHERE "userId" = $1 AND "entityId" = $2`, [u.id, e1]);
    await app.get(SyncMaintenance).purge();
    expect((await ds.query(`SELECT count(*)::int c FROM sync_tombstones WHERE "userId" = $1`, [u.id]))[0].c).toBe(1);
    expect((await ds.query(`SELECT "purgedRev" FROM user_sync WHERE "userId" = $1`, [u.id]))[0].purgedRev).toBe('3');
    expect(await pull(u.token, old)).toEqual({ rev: 0, hasMore: false, resetRequired: true, changes: [] }); // 2 < 3
    expect((await pull(u.token, mid)).resetRequired).toBe(false); // 3 >= 3: saw the purged delete
    expect((await pull(u.token, mid)).changes.map((c) => c.id)).toEqual([e2]);
    expect((await pull(u.token, 0)).resetRequired).toBe(false);
    expect((await pull(u.token, 999)).resetRequired).toBe(true);
    // sync_ops older than 7 days go too
    const o = uuid();
    await push(u.token, [del('expense', uuid(), o)]);
    await ds.query(`UPDATE sync_ops SET "createdAt" = now() - interval '8 days' WHERE "opId" = $1`, [o]);
    await app.get(SyncMaintenance).purge();
    expect((await ds.query(`SELECT count(*)::int c FROM sync_ops WHERE "opId" = $1`, [o]))[0].c).toBe(0);
  });

  it('boot backfill gives pre-existing rows (rev 0) a rev, idempotently, so the first pull returns them', async () => {
    const u = await register(app, 'bf');
    const ac = uuid(), e1 = uuid();
    await ds.query(`INSERT INTO accounts (id, name, type, "userId", rev) VALUES ($1, 'Old', 'cash', $2, 0)`, [ac, u.id]);
    await ds.query(`INSERT INTO expenses (id, amount, description, category, date, "userId", rev) VALUES ($1, 4, 'old', 'food', $2, $3, 0)`, [e1, today, u.id]);
    expect((await pull(u.token)).changes).toHaveLength(0);
    const m = app.get(SyncMaintenance);
    expect(await m.backfill()).toBeGreaterThanOrEqual(1);
    const p = await pull(u.token);
    expect(p.changes.map((c) => c.id)).toEqual([ac, e1]);
    expect(p.rev).toBe(2);
    await m.backfill();
    expect((await pull(u.token)).rev).toBe(2);
    await http().post('/expenses').set(bearer(u.token)).send(exp()).expect(201);
    expect((await pull(u.token, 2)).changes[0].rev).toBe(3);
  });

  it('account deletion removes counter, tombstones and op records', async () => {
    const u = await register(app, 'gone');
    const id = uuid();
    await push(u.token, [up('expense', id, exp())]);
    await http().delete(`/expenses/${id}`).set(bearer(u.token)).expect(204);
    await http().delete('/users/account').set(bearer(u.token)).send({ password: 'Tr0ub4dor&3-horse' }).expect(204);
    for (const t of ['user_sync', 'sync_tombstones', 'sync_ops', 'saving_goals']) {
      expect((await ds.query(`SELECT count(*)::int c FROM ${t} WHERE "userId" = $1`, [u.id]))[0].c).toBe(0);
    }
  });
});
