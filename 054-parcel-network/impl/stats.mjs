// Two counts and one aggregate are three statements, not a table scan in the
// body. The dead list is the queue's own view.
export async function stats(input, io) {
  const parcels = await io.count('Parcel', {});
  const delivered = await io.count('Parcel', { where: { status: 'delivered' } });
  const codCents = await io.aggregate('Parcel', { field: 'codCents', op: 'sum' });
  const dead = await io.dead('scan');
  return { result: { parcels, delivered, codCents: Number(codCents || 0), dead: dead.length } };
}
