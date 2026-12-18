import { subjectHash } from './lib/subject.mjs';

export async function subject(input, io) {
  const email = String(input.subjectEmail || '').trim().toLowerCase();
  if (!email) return { error: 'Invalid' };
  const hash = await subjectHash(io, email);

  const datasets = ['Customer', 'OrderNote', 'SupportTicket'];
  const remaining = [];
  for (const dataset of datasets) {
    const count = await io.count(dataset, { where: { subjectHash: hash } });
    remaining.push({ dataset, rows: Number(count || 0) });
  }

  const found = await io.find('ErasureRequest', { where: { subjectHash: hash }, limit: 50 });
  const rows = (found && found.items) || [];
  const active = rows.filter((row) => row.state !== 'certified' && row.state !== 'failed').length;
  return { result: { subjectHash: hash, remaining, requests: rows.length, active } };
}
