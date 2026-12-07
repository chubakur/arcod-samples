// One delayed queue message is the clock: Arcod does not run cron by itself
// (a workflow's trigger is data, #40/#12). The claim on seq makes a retried
// message harmless, and the next tick is published before any work, so one bad
// schedule cannot stop the clock.

function cronSetTick(text, min, max) {
  const set = new Set();
  for (const part of String(text).split(',')) {
    const pieces = part.split('/');
    let step = 1;
    let range = pieces[0];
    if (pieces.length === 2) {
      step = Number(pieces[1]);
      if (!Number.isInteger(step) || step < 1) return null;
    } else if (pieces.length > 2) {
      return null;
    }
    let lo;
    let hi;
    if (range === '*') {
      lo = min;
      hi = max;
    } else if (range.includes('-')) {
      const bounds = range.split('-');
      lo = Number(bounds[0]);
      hi = Number(bounds[1]);
    } else {
      lo = Number(range);
      hi = lo;
    }
    if (!Number.isInteger(lo) || !Number.isInteger(hi)) return null;
    if (lo < min || hi > max || lo > hi) return null;
    for (let value = lo; value <= hi; value += step) set.add(value);
  }
  return set.size > 0 ? set : null;
}

function cronParseTick(rule) {
  const text = String(rule || '').trim();
  const every = /^@every\s+(\d+)(s|m|h)$/.exec(text);
  if (every) {
    const unit = every[2] === 's' ? 1 : every[2] === 'm' ? 60 : 3600;
    return { every: Number(every[1]) * unit };
  }
  const fields = text.split(/\s+/);
  if (fields.length !== 5) return null;
  const minute = cronSetTick(fields[0], 0, 59);
  const hour = cronSetTick(fields[1], 0, 23);
  const day = cronSetTick(fields[2], 1, 31);
  const month = cronSetTick(fields[3], 1, 12);
  const weekday = cronSetTick(fields[4], 0, 6);
  if (!minute || !hour || !day || !month || !weekday) return null;
  return { minute, hour, day, month, weekday };
}

function cronNextTick(rule, fromMs) {
  const parsed = cronParseTick(rule);
  if (!parsed) return '';
  if (parsed.every) return new Date(fromMs + parsed.every * 1000).toISOString();
  const at = new Date(fromMs);
  at.setUTCSeconds(0, 0);
  at.setUTCMinutes(at.getUTCMinutes() + 1);
  for (let step = 0; step < 366 * 24 * 60; step += 1) {
    const minute = at.getUTCMinutes();
    const hour = at.getUTCHours();
    const day = at.getUTCDate();
    const month = at.getUTCMonth() + 1;
    const weekday = at.getUTCDay();
    if (parsed.minute.has(minute) && parsed.hour.has(hour)
      && parsed.day.has(day) && parsed.month.has(month) && parsed.weekday.has(weekday)) {
      return at.toISOString();
    }
    at.setUTCMinutes(at.getUTCMinutes() + 1);
  }
  return '';
}

export async function tick(input, io) {
  const seq = Number(input.seq || 0);
  if (!Number.isInteger(seq) || seq < 1) return { result: { skipped: true } };
  const won = await io.claim('clock:seq:' + String(seq), 180);
  if (!won) return { result: { skipped: true } };

  // Keep the clock alive even if this sweep throws: the retry sees the claim
  // and returns, while the next sequence is already in the broker.
  await io.queuePublishLater('tick', { seq: seq + 1 }, 2);

  const nowMs = Date.now();
  const now = new Date(nowMs).toISOString();
  const due = await io.find('Schedule', {
    where: { paused: false, nextAt: { lte: now } },
    order: 'nextAt asc',
    limit: 25,
  });
  let started = 0;
  for (const schedule of due.items || []) {
    const nextAt = cronNextTick(schedule.rule, nowMs);
    if (!nextAt) {
      await io.update('Schedule', schedule.id, { paused: true, phase: 'invalid_rule', updatedAt: now });
      continue;
    }
    const claimed = await io.updateWhere('Schedule', { id: schedule.id, nextAt: schedule.nextAt }, {
      nextAt,
      lastRunAt: now,
      runCount: { inc: 1 },
      updatedAt: now,
    });
    if (Number((claimed && claimed.updated) || 0) !== 1) continue;

    const runId = await io.new();
    await io.insert('ScheduleRun', {
      id: runId,
      scheduleId: schedule.id,
      ownerId: schedule.ownerId,
      phase: 'queued',
      batchCount: 0,
      okBatches: 0,
      failedBatches: 0,
      attempts: 0,
      payloadBytes: Number(schedule.datasetBytes || 0),
      qualityPct: 0,
      reportKey: '',
      startedAt: now,
      finishedAt: '',
      error: '',
    });
    await io.queuePublish('run_requested', {
      runId,
      scheduleId: schedule.id,
      datasetKey: schedule.datasetKey,
      batchSize: Number(schedule.batchSize || 50),
      channel: schedule.channel,
      maxAttempts: Number(schedule.maxAttempts || 1),
      at: now,
    });
    started += 1;
  }
  return { result: { seq, started } };
}
