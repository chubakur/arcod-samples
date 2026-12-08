export async function stats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const declarations = await io.count('Declaration', {});
  const cleared = await io.count('Declaration', { where: { status: 'cleared' } });
  const inspection = await io.count('Declaration', { where: { status: 'inspection' } });
  const rejected = await io.count('Declaration', { where: { status: 'rejected' } });
  const dutyCents = await io.aggregate('Declaration', { field: 'dutyCents', op: 'sum' });
  const vatCents = await io.aggregate('Declaration', { field: 'vatCents', op: 'sum' });
  return {
    result: {
      declarations,
      cleared,
      inspection,
      rejected,
      dutyCents: Number(dutyCents || 0),
      vatCents: Number(vatCents || 0),
    },
  };
}
