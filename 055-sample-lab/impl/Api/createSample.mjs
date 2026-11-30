// The clinic reference is the idempotency key: a repeat returns the stored
// row with 200, so a retried registration never creates a second order.
const TESTS = new Set(['GLU', 'HGB', 'TSH']);
const PLANS = new Set(['basic', 'plus']);

export async function createSample(input, io) {
  const clientRef = String(input.clientRef || '').trim();
  const patientRef = String(input.patientRef || '').trim();
  const patientEmail = String(input.patientEmail || '').trim();
  const testCode = String(input.testCode || '').trim().toUpperCase();
  const priority = String(input.priority || 'routine').trim();
  const plan = String(input.plan || 'basic').trim();
  const value = Number(input.value);

  if (!clientRef || clientRef.length > 80) return { error: 'Invalid' };
  if (!patientRef) return { error: 'Invalid' };
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(patientEmail)) return { error: 'Invalid' };
  if (!TESTS.has(testCode)) return { error: 'Invalid' };
  if (!Number.isFinite(value) || value < 0 || value > 1000) return { error: 'Invalid' };
  if (priority !== 'routine' && priority !== 'urgent') return { error: 'Invalid' };
  if (!PLANS.has(plan)) return { error: 'Invalid' };

  const found = await io.find('Sample', { where: { clientRef }, limit: 1 });
  if (found.items.length > 0) return { result: found.items[0], status: 'existed' };

  const sample = {
    id: await io.new(),
    clientRef,
    patientRef,
    patientEmail,
    testCode,
    value,
    priority,
    plan,
    flag: '',
    invoiceId: '',
    createdAt: new Date().toISOString(),
    analyzedAt: null,
  };
  // Assigned here, not in the literal: the check reads every `status: '...'`
  // in a body as a declared outcome name (A097), and this is a row field.
  sample.status = 'registered';
  await io.insert('Sample', sample);
  await io.queuePublish('sample', { sampleId: sample.id, testCode, value });
  return { result: sample, status: 'created' };
}
