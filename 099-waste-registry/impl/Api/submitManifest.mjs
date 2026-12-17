// Creates a queued waste manifest, validates the hauler licence, snapshots
// the manifest to S3 and wakes Go Inspector. The kv claim is a fast duplicate
// gate; the composite unique is the source of truth.
export async function submitManifest(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('carrier')) return { error: 'Forbidden' };
  const siteId = String(input.siteId || '').trim();
  const reference = String(input.reference || '').trim().toUpperCase();
  const wasteClass = String(input.wasteClass || '').trim().toUpperCase();
  const weightKg = Number(input.weightKg);
  if (!siteId) return { error: 'Invalid' };
  if (!/^MAN-[0-9]{3,8}$/.test(reference)) return { error: 'Invalid' };
  if (!/^[A-C]$/.test(wasteClass)) return { error: 'Invalid' };
  if (!Number.isInteger(weightKg) || weightKg < 1 || weightKg > 5000) return { error: 'Invalid' };
  const carrier = await io.fetch('Carrier', String(actor.id || ''));
  if (!carrier) return { error: 'NotFound' };
  const site = await io.fetch('Site', siteId);
  if (!site) return { error: 'NotFound' };
  const today = new Date().toISOString().slice(0, 10);
  if (String(carrier.licenseUntil || '') < today) return { error: 'Conflict' };
  const claimKey = 'manifestreq:' + String(actor.id || '') + ':' + reference;
  const won = await io.claim(claimKey, 2592000);
  if (!won) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const manifestKey = 'manifests/' + id + '.json';
  const snapshot = {
    manifestId: id,
    siteId,
    siteCode: String(site.code || ''),
    carrierId: String(actor.id || ''),
    carrierEmail: String(actor.email || '').toLowerCase(),
    carrierCode: String(carrier.code || ''),
    carrierClasses: String(carrier.classes || ''),
    reference,
    wasteClass,
    weightKg,
    day: now.slice(0, 10),
    createdAt: now,
  };
  await io.blobPut(manifestKey, JSON.stringify(snapshot), 'application/json');
  const row = {
    id,
    siteId,
    siteCode: snapshot.siteCode,
    carrierId: snapshot.carrierId,
    carrierEmail: snapshot.carrierEmail,
    carrierCode: snapshot.carrierCode,
    reference,
    wasteClass,
    weightKg,
    state: 'queued',
    acceptedKg: 0,
    rejectedKg: 0,
    reason: '',
    ticketNo: '',
    gate: '',
    levyCents: 0,
    feeCents: 0,
    checkedKey: '',
    ticketKey: '',
    csvKey: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Manifest', row);
  await io.queuePublish('manifest_submitted', { manifestId: id, siteId, manifestKey });
  return { result: { manifestId: id, manifestKey, reference, weightKg } };
}
