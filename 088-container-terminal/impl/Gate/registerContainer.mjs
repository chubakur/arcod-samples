// The manifest is a document, not a row: it is sealed into S3 once and the
// container keeps the key. A repeated code is the unique rule's 409.
export async function registerContainer(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('operator')) return { error: 'Forbidden' };

  const code = String(input.code || '').trim().toUpperCase();
  const size = Number(input.size || 0);
  const weightKg = Number(input.weightKg || 0);
  const shipper = String(input.shipper || '').trim();
  const consigneeEmail = String(input.consigneeEmail || '').trim();
  const declaredValueCents = Number(input.declaredValueCents || 0);

  if (!/^[A-Z]{4}[0-9]{7}$/.test(code)) return { error: 'Invalid' };
  if (size !== 20 && size !== 40) return { error: 'Invalid' };
  if (!Number.isInteger(weightKg) || weightKg <= 0 || weightKg > 34000) return { error: 'Invalid' };
  if (!shipper || !consigneeEmail) return { error: 'Invalid' };
  if (!Number.isInteger(declaredValueCents) || declaredValueCents <= 0) return { error: 'Invalid' };

  let manifest = null;
  try {
    manifest = JSON.parse(String(input.manifest || ''));
  } catch (err) {
    return { error: 'Invalid' };
  }
  const hsCode = String((manifest && manifest.hsCode) || '').trim();
  const goods = String((manifest && manifest.goods) || '').trim();
  if (!hsCode || !goods) return { error: 'Invalid' };

  const id = await io.new();
  const manifestKey = 'manifests/' + code + '.json';
  await io.blobPut(manifestKey, JSON.stringify({ code, size, weightKg, shipper, hsCode, goods }), 'application/json');

  const now = new Date().toISOString();
  await io.insert('Container', {
    id,
    code,
    size,
    weightKg,
    shipper,
    consigneeEmail,
    manifestKey,
    declaredValueCents,
    state: 'registered',
    block: '',
    crane: '',
    customs: 'pending',
    invoiceId: '',
    createdAt: now,
  });
  return {
    result: {
      id, code, size, weightKg, shipper, consigneeEmail, declaredValueCents,
      state: 'registered', block: '', crane: '', customs: 'pending', invoiceId: '', createdAt: now,
    },
  };
}
