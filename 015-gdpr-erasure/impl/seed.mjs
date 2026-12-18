// Demo PII: two subjects, three tables. Seeded through the API so a smoke run
// starts from a known state instead of a hand-written SQL script.
const PEOPLE = [
  {
    email: 'alice@example.com',
    name: 'Alice Ivanova',
    plan: 'pro',
    notes: ['Prefers email', 'Called about invoice 41'],
    tickets: ['Cannot log in', 'Refund question']
  },
  {
    email: 'bob@example.com',
    name: 'Bob Petrov',
    plan: 'free',
    notes: ['Asked for a demo'],
    tickets: ['Feature request']
  }
];

import { subjectHash } from './lib/subject.mjs';

export async function seed(input, io) {
  const existing = await io.count('Customer', { where: {} });
  if (Number(existing || 0) > 0) return { result: { ok: true, queued: 0 } };

  const now = new Date().toISOString();
  for (const person of PEOPLE) {
    const hash = await subjectHash(io, person.email);
    const customerId = await io.new();
    await io.insert('Customer', {
      id: customerId,
      subjectHash: hash,
      email: person.email,
      name: person.name,
      plan: person.plan,
      createdAt: now
    });
    for (const body of person.notes) {
      await io.insert('OrderNote', {
        id: await io.new(),
        customerId,
        subjectHash: hash,
        body,
        createdAt: now
      });
    }
    for (const subject of person.tickets) {
      await io.insert('SupportTicket', {
        id: await io.new(),
        subjectHash: hash,
        subject,
        body: 'ticket body',
        status: 'open',
        createdAt: now
      });
    }
  }
  return { result: { ok: true, queued: 1 } };
}
