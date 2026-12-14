// Python settled the period into S3. This consumer is the only writer of
// statements: it records each payee once, mails the amount, appends the OLAP
// metric, reports the period to the society and closes the batch. A rerun
// after the period is reported is a no-op, so a duplicate delivery cannot pay
// a writer twice.
function readObject(raw) {
  if (raw == null) return '';
  if (typeof raw === 'string') return raw;
  return Buffer.from(raw).toString('utf8');
}

function keyOf(row) {
  return String(row.period) + '|' + String(row.payee) + '|' + String(row.role);
}

export async function announceSettlement(input, io) {
  const period = String(input.period || '');
  const statementsKey = String(input.statementsKey || '');
  const totalCents = Number(input.totalCents || 0);
  if (!period || !statementsKey) return { ok: false, reason: 'missing_input' };

  const foundRuns = await io.find('PeriodRun', { where: { period }, limit: 1 });
  const run = (Array.isArray(foundRuns) ? foundRuns[0] : ((foundRuns && foundRuns.items) || [])[0]);
  if (run && String(run.state) === 'reported') return { ok: true, skipped: true };

  if (!run) {
    const doc = JSON.parse(readObject(await io.blobGetBytes(statementsKey)) || '{}');
    const rows = Array.isArray(doc.statements) ? doc.statements : [];
    const existing = await io.find('Statement', { where: { period }, limit: 500 });
    const have = new Set((Array.isArray(existing) ? existing : ((existing && existing.items) || []))
      .map((row) => keyOf(row)));

    const now = new Date().toISOString();
    for (const row of rows) {
      const payee = String(row.payee || '').trim().toLowerCase();
      const role = String(row.role || 'writer');
      if (!payee) continue;
      const key = period + '|' + payee + '|' + role;
      if (have.has(key)) continue;
      await io.insert('Statement', {
        id: await io.new(),
        period,
        payee,
        role,
        amountCents: Number(row.amountCents || 0),
        plays: Number(row.plays || 0),
        state: 'issued',
        createdAt: now,
      });
      await io.mailSend({
        from: 'royalties@clearing.test',
        to: payee,
        subject: 'Royalty statement ' + period + ' — ' + role,
        text: 'Your ' + role + ' share for ' + period + ' is '
          + (Number(row.amountCents || 0) / 100).toFixed(2) + ' EUR.'
          + String.fromCharCode(10)
          + 'Plays: ' + Number(row.plays || 0) + String.fromCharCode(10)
          + 'Statement: ' + period + String.fromCharCode(10),
      });
      have.add(key);
    }

    await io.insert('PeriodRun', {
      id: await io.new(),
      period,
      totalCents,
      statementCount: Number(input.statementCount || rows.length),
      lineCount: Number(input.lineCount || 0),
      societyRef: '',
      state: 'pending',
      createdAt: now,
    });

    for (const row of rows) {
      const payee = String(row.payee || '').trim().toLowerCase();
      if (!payee) continue;
      await io.olapAppend('RoyaltyMetric', {
        id: period + ':' + payee + ':' + String(row.role || 'writer'),
        period,
        payee,
        role: String(row.role || 'writer'),
        amountCents: Number(row.amountCents || 0),
        plays: Number(row.plays || 0),
        at: now,
      });
    }
  }

  const reply = await io.remote('SocietyGateway', 'report', {
    period,
    totalCents,
    statementCount: Number(input.statementCount || 0),
    reference: period + '-' + Date.now(),
  });
  const status = Number((reply || {}).status || 0);
  const body = (reply && reply.body) || {};
  if (status < 200 || status >= 300 || !body.accepted || !body.reference) {
    throw new Error('society report failed: status ' + status + ' ' + String(body.reason || ''));
  }

  const rows = await io.find('PeriodRun', { where: { period }, limit: 1 });
  const current = (Array.isArray(rows) ? rows[0] : ((rows && rows.items) || [])[0]);
  if (current) {
    await io.update('PeriodRun', String(current.id), {
      societyRef: String(body.reference),
      totalCents,
      statementCount: Number(input.statementCount || 0),
      lineCount: Number(input.lineCount || 0),
      state: 'reported',
    });
  }

  const batches = await io.find('Batch', { where: { period }, limit: 20 });
  for (const row of (Array.isArray(batches) ? batches : ((batches && batches.items) || []))) {
    await io.update('Batch', String(row.id), {
      state: 'settled',
      lineCount: Number(input.lineCount || 0),
      included: Number(input.included || 0),
      unmatched: Number(input.unmatched || 0),
      grossCents: Number(input.grossCents || 0),
    });
  }
  return { ok: true, period, totalCents, societyRef: String(body.reference) };
}
