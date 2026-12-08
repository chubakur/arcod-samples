export async function addLine(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const declarationId = String(input.declarationId || '');
  const declaration = await io.fetch('Declaration', declarationId);
  if (!declaration) return { error: 'NotFound' };
  if (declaration.brokerId !== actor.id) return { error: 'Forbidden' };
  if (declaration.status !== 'draft') return { error: 'Conflict' };

  const sku = String(input.sku || '').trim();
  const description = String(input.description || '').trim();
  const qty = Number(input.qty || 0);
  const unitValueCents = Number(input.unitValueCents || 0);
  const weightGrams = Number(input.weightGrams || 0);
  const originCountry = String(input.originCountry || '').trim().toUpperCase();
  if (!sku || !description || !Number.isInteger(qty) || qty <= 0
      || !Number.isInteger(unitValueCents) || unitValueCents < 0
      || !Number.isInteger(weightGrams) || weightGrams <= 0
      || originCountry.length !== 2) {
    return { error: 'Invalid' };
  }

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('DeclarationLine', {
    id,
    declarationId,
    sku,
    description,
    qty,
    unitValueCents,
    weightGrams,
    originCountry,
    hsCode: '',
    dutyRateBps: 0,
    dutyCents: 0,
    createdAt: now,
  });
  await io.updateWhere('Declaration', { id: declarationId }, {
    lines: { inc: 1 },
    valueCents: { inc: qty * unitValueCents },
    updatedAt: now,
  });
  return { result: { id, declarationId, hsCode: '', dutyRateBps: 0, dutyCents: 0 } };
}
