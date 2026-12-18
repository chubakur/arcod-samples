export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const branches = await io.count('Branch', { where: {} });
  const drugs = await io.count('Drug', { where: {} });
  const prescriptions = await io.count('Prescription', { where: {} });
  const dispensed = await io.count('Prescription', { where: { state: 'dispensed' } });
  const returned = await io.count('Prescription', { where: { state: 'returned' } });
  const rejected = await io.count('Prescription', { where: { state: 'rejected' } });
  const dispenseRows = await io.count('Dispense', { where: {} });
  const returnRequests = await io.count('ReturnRequest', { where: {} });
  const returnsApproved = await io.count('ReturnRequest', { where: { state: 'approved' } });
  const copayCents = await io.aggregate('Dispense', { field: 'copayCents', op: 'sum', where: {} });
  const coveredCents = await io.aggregate('Dispense', { field: 'coveredCents', op: 'sum', where: {} });
  const rebateCents = await io.aggregate('Dispense', { field: 'rebateCents', op: 'sum', where: {} });
  const returnCreditCents = await io.aggregate('ReturnRequest', { field: 'creditCents', op: 'sum', where: { state: 'approved' } });
  const dmRows = await io.olapSelect('DispenseMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const rmRows = await io.olapSelect('ReturnMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const dispenseMetrics = Number(((dmRows || [])[0] || {}).n || 0);
  const returnMetrics = Number(((rmRows || [])[0] || {}).n || 0);
  return {
    result: {
      branches: Number(branches || 0),
      drugs: Number(drugs || 0),
      prescriptions: Number(prescriptions || 0),
      dispensed: Number(dispensed || 0),
      returned: Number(returned || 0),
      rejected: Number(rejected || 0),
      dispenseRows: Number(dispenseRows || 0),
      returnRequests: Number(returnRequests || 0),
      returnsApproved: Number(returnsApproved || 0),
      copayCents: Number(copayCents || 0),
      coveredCents: Number(coveredCents || 0),
      rebateCents: Number(rebateCents || 0),
      returnCreditCents: Number(returnCreditCents || 0),
      dispenseMetrics,
      returnMetrics,
    },
  };
}
