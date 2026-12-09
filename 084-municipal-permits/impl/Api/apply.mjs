// The door validates the shape, writes the row and hands the snapshot to the
// fee desk. It deliberately does not price the permit: that is Python's job.
const KINDS = ['building', 'event', 'sign'];
const ZONES = ['residential', 'commercial', 'historic', 'industrial'];

export async function apply(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const kind = String(input.kind || '');
  const zone = String(input.zone || '');
  const areaSqm = Number(input.areaSqm || 0);
  const address = String(input.address || '').trim();
  const description = String(input.description || '').trim();
  if (!KINDS.includes(kind) || !ZONES.includes(zone)) return { error: 'Invalid' };
  if (!Number.isInteger(areaSqm) || areaSqm < 1 || areaSqm > 5000) return { error: 'Invalid' };
  if (address.length < 5 || description.length < 5) return { error: 'Invalid' };

  const open = await io.find('Application', {
    where: { address, status: { in: ['submitted', 'awaiting_payment', 'paid'] } },
    limit: 1,
  });
  if (((open && open.items) || []).length > 0) return { error: 'Conflict' };

  const id = await io.new();
  const now = new Date().toISOString();
  const snapshotKey = 'applications/' + id + '.json';
  await io.insert('Application', {
    id,
    applicantId: String(actor.id),
    applicantEmail: String(actor.email || ''),
    kind,
    zone,
    areaSqm,
    address,
    description,
    status: 'submitted',
    feeCents: 0,
    paidCents: 0,
    invoiceRef: '',
    permitNumber: '',
    snapshotKey,
    reportKey: '',
    evidenceCount: 0,
    evidenceKeys: [],
    inspectionState: 'none',
    verdict: '',
    findings: '',
    reminderSent: 0,
    createdAt: now,
    updatedAt: now,
  });

  const snapshot = {
    id, kind, zone, areaSqm, address, description,
    applicantId: String(actor.id),
    applicantEmail: String(actor.email || ''),
    createdAt: now,
  };
  await io.blobPut(snapshotKey, JSON.stringify(snapshot), 'application/json');
  await io.queuePublish('application_submitted', { applicationId: id, snapshotKey });
  await io.queuePublishLater('permit_reminder', { applicationId: id }, 3);

  await io.mailSend({
    from: 'permits@city.test',
    to: String(actor.email || ''),
    subject: 'Application received ' + id,
    text: 'Your ' + kind + ' permit application for ' + address + ' was received.'
      + String.fromCharCode(10) + 'Kind: ' + kind + ', zone: ' + zone + ', area: ' + areaSqm + ' sqm.'
      + String.fromCharCode(10),
  });

  return { result: { id, status: 'submitted', snapshotKey } };
}
