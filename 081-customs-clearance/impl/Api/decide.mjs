// The last step. A high score stops the entry for inspection; otherwise the
// customs authority answers over HTTP. A 5xx is thrown back to the queue (the
// job retries), an accepted entry is recorded in Postgres and in ClickHouse.
export async function decide(input, io) {
  const declarationId = String(input.declarationId || '');
  const declaration = await io.fetch('Declaration', declarationId);
  if (!declaration) return { result: { ok: false } };
  if (['cleared', 'rejected', 'inspection'].includes(String(declaration.status))) {
    return { result: { ok: true, skipped: true, status: declaration.status } };
  }

  const riskScore = Number(input.riskScore || 0);
  const hits = Number(input.hits || 0);
  const reason = String(input.reason || '');
  const now = new Date().toISOString();
  // A retry after a 5xx must not add a second screening row.
  const firstVisit = await io.counter('screenrow:' + declarationId, 1, 3600);
  if (Number(firstVisit) === 1) {
    await io.insert('ScreenResult', {
      id: await io.new(),
      declarationId,
      subject: declaration.importer,
      hits,
      riskScore,
      reason,
      createdAt: now,
    });
  }

  if (riskScore >= 70) {
    await io.update('Declaration', declarationId, {
      riskScore,
      status: 'inspection',
      note: reason,
      updatedAt: now,
    });
    if (declaration.brokerEmail) {
      await io.mailSend({
        from: 'brokerage@customs-house.test',
        to: String(declaration.brokerEmail),
        subject: 'Customs: inspection required for ' + declaration.importer,
        text: 'Declaration ' + declarationId + ' scored ' + riskScore + '.' + String.fromCharCode(10)
          + reason + String.fromCharCode(10),
      });
    }
    return { result: { ok: true, status: 'inspection', riskScore } };
  }

  const found = await io.find('DeclarationLine', { where: { declarationId }, limit: 200 });
  const lines = (found && found.items) || [];
  const payload = lines.map((line) => ({
    hsCode: String(line.hsCode),
    qty: Number(line.qty),
    valueCents: Number(line.qty) * Number(line.unitValueCents),
  }));

  let reply = null;
  try {
    reply = await io.remote('Customs', 'submit', {
      declarationId,
      importer: declaration.importer,
      originCountry: declaration.originCountry,
      valueCents: Number(declaration.valueCents || 0),
      dutyCents: Number(declaration.dutyCents || 0),
      vatCents: Number(declaration.vatCents || 0),
      lines: JSON.stringify(payload),
    });
  } catch (err) {
    // The authority is unreachable: leave the status alone and let the queue
    // retry the message with its backoff.
    throw new Error('customs authority refused: ' + (err && err.message ? err.message : err));
  }
  // io.remote answers the HTTP envelope. A 5xx is not a rejection: throw so
  // the queue redelivers the message with its backoff.
  const httpStatus = Number((reply && reply.status) || 200);
  if (httpStatus >= 500) {
    throw new Error('customs authority answered ' + httpStatus);
  }
  const body = reply && reply.body ? reply.body : reply;
  const outcome = String((body && body.status) || '');

  if (outcome === 'cleared') {
    const entryNumber = String(body.entryNumber || '');
    await io.update('Declaration', declarationId, {
      riskScore,
      status: 'cleared',
      entryNumber,
      note: '',
      updatedAt: now,
    });

    const byChapter = new Map();
    for (const line of lines) {
      const chapter = String(line.hsCode || '').slice(0, 2) || '00';
      const value = Number(line.qty) * Number(line.unitValueCents);
      const current = byChapter.get(chapter) || { dutyCents: 0, vatCents: 0 };
      current.dutyCents += Number(line.dutyCents || 0);
      current.vatCents += Math.round((value + Number(line.dutyCents || 0)) * 0.2);
      byChapter.set(chapter, current);
    }
    for (const [chapter, totals] of byChapter) {
      await io.olapAppend('DutyEvent', {
        id: declarationId + '-' + chapter,
        declarationId,
        importer: declaration.importer,
        chapter,
        dutyCents: totals.dutyCents,
        vatCents: totals.vatCents,
        at: now,
      }, { idempotencyKey: 'clear:' + declarationId + ':' + chapter });
    }

    if (declaration.brokerEmail) {
      await io.mailSend({
        from: 'brokerage@customs-house.test',
        to: String(declaration.brokerEmail),
        subject: 'Customs: entry ' + entryNumber + ' cleared',
        text: 'Importer: ' + declaration.importer + String.fromCharCode(10)
          + 'Duty: ' + declaration.dutyCents + ' cents' + String.fromCharCode(10)
          + 'VAT: ' + declaration.vatCents + ' cents' + String.fromCharCode(10),
      });
    }
    return { result: { ok: true, status: 'cleared', entryNumber } };
  }

  const rejectReason = String((body && body.reason) || 'rejected by the authority');
  await io.update('Declaration', declarationId, {
    riskScore,
    status: 'rejected',
    note: rejectReason,
    updatedAt: now,
  });
  if (declaration.brokerEmail) {
    await io.mailSend({
      from: 'brokerage@customs-house.test',
      to: String(declaration.brokerEmail),
      subject: 'Customs: entry rejected for ' + declaration.importer,
      text: rejectReason + String.fromCharCode(10),
    });
  }
  return { result: { ok: true, status: 'rejected', reason: rejectReason } };
}
