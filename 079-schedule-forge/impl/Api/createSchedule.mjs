// A schedule is created together with its dataset: the body becomes one S3
// object, the row keeps only the key, size and line count. The first run is
// due immediately; the tick job advances nextAt after it fires.
//
// The five-field cron parser is deliberately small: *, lists, ranges and
// steps; UTC. The same parser lives in tick.mjs because impl bodies share one
// module and a helper is not importable across operation files.

function cronSetCreate(text, min, max) {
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

function cronParseCreate(rule) {
  const text = String(rule || '').trim();
  const every = /^@every\s+(\d+)(s|m|h)$/.exec(text);
  if (every) {
    const unit = every[2] === 's' ? 1 : every[2] === 'm' ? 60 : 3600;
    return { every: Number(every[1]) * unit };
  }
  const fields = text.split(/\s+/);
  if (fields.length !== 5) return null;
  const minute = cronSetCreate(fields[0], 0, 59);
  const hour = cronSetCreate(fields[1], 0, 23);
  const day = cronSetCreate(fields[2], 1, 31);
  const month = cronSetCreate(fields[3], 1, 12);
  const weekday = cronSetCreate(fields[4], 0, 6);
  if (!minute || !hour || !day || !month || !weekday) return null;
  return { minute, hour, day, month, weekday };
}

export async function createSchedule(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };

  const name = String(input.name || '').trim();
  const rule = String(input.rule || '').trim();
  const channel = String(input.channel || '').trim();
  const content = String(input.content || '');
  const batchSize = Number(input.batchSize);
  const maxAttempts = Number(input.maxAttempts);

  if (!name || !channel || !content) return { error: 'Invalid' };
  if (!cronParseCreate(rule)) return { error: 'Invalid' };
  if (!Number.isInteger(batchSize) || batchSize < 1 || batchSize > 100) return { error: 'Invalid' };
  if (!Number.isInteger(maxAttempts) || maxAttempts < 1 || maxAttempts > 10) return { error: 'Invalid' };
  if (Buffer.byteLength(content, 'utf8') > 55000) return { error: 'Invalid' };

  const normalized = content.replace(/\r\n/g, '\n').replace(/\s+$/, '');
  const lines = normalized ? normalized.split('\n').length : 0;
  if (lines < 1) return { error: 'Invalid' };

  const now = new Date().toISOString();
  const id = await io.new();
  const datasetKey = 'datasets/' + id + '.jsonl';
  const bytes = Buffer.byteLength(normalized + '\n', 'utf8');

  await io.blobPut(datasetKey, normalized + '\n', 'text/plain; charset=utf-8');
  await io.insert('Schedule', {
    id,
    ownerId: actor.id,
    ownerEmail: String(actor.email || ''),
    name,
    rule,
    channel,
    datasetKey,
    datasetBytes: bytes,
    lines,
    batchSize,
    maxAttempts,
    paused: false,
    phase: 'active',
    nextAt: now,
    lastRunAt: '',
    runCount: 0,
    failStreak: 0,
    createdAt: now,
    updatedAt: now,
  });

  // Boot the clock once. Every later tick is a delayed message published by
  // tick itself; the claim makes duplicate creates harmless.
  const booted = await io.claim('clock:boot', 86400);
  if (booted) {
    await io.queuePublishLater('tick', { seq: 1 }, 1);
  }

  if (actor.email) {
    await io.mailSend({
      from: 'scheduler@forge.test',
      to: String(actor.email),
      subject: 'Schedule created: ' + name,
      text: 'Schedule ' + name + ' (' + id + ') will deliver ' + String(lines)
        + ' lines in batches of ' + String(batchSize) + ' to ' + channel
        + ' on rule ' + rule + '.' + String.fromCharCode(10),
    });
  }

  return { result: { id, name, rule, nextAt: now } };
}
