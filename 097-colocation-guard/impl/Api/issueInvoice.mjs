// Ops closes a period for a contract: aggregates the assessments, creates the
// Invoice, writes its CSV to S3 and mails the customer.
export async function issueInvoice(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('ops') && !roles.includes('admin')) return { error: 'Forbidden' };
  const contractId = String(input.contractId || '').trim();
  const period = String(input.period || '').trim();
  if (!contractId) return { error: 'Invalid' };
  if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(period)) return { error: 'Invalid' };
  const contract = await io.fetch('Contract', contractId);
  if (!contract) return { error: 'NotFound' };
  if (String(contract.state || '') === 'invoiced') return { error: 'Conflict' };
  const existing = await io.find('Invoice', { where: { contractId, period }, limit: 1 });
  const existingRows = Array.isArray(existing) ? existing : ((existing && existing.items) || []);
  if (existingRows.length > 0) return { error: 'Conflict' };
  const batches = Number(await io.count('Assessment', { where: { contractId } }) || 0);
  if (batches < 1) return { error: 'Conflict' };
  const chargeCents = Number(await io.aggregate('Assessment', {
    field: 'chargeCents',
    op: 'sum',
    where: { contractId },
  }) || 0);
  const energyWh = Number(contract.totalEnergyWh || 0);
  const overageWh = Number(contract.totalOverageWh || 0);
  const id = await io.new();
  const now = new Date().toISOString();
  const csvKey = 'invoices/' + id + '.csv';
  const csv = 'contractId,period,batches,energyWh,overageWh,chargeCents\n'
    + contractId + ',' + period + ',' + batches + ',' + energyWh + ',' + overageWh + ',' + chargeCents + '\n';
  await io.blobPut(csvKey, csv, 'text/csv');
  const row = {
    id,
    contractId,
    customerId: String(contract.customerId || ''),
    period,
    batches,
    energyWh,
    overageWh,
    chargeCents,
    csvKey,
    createdAt: now,
  };
  await io.insert('Invoice', row);
  await io.update('Contract', contractId, { state: 'invoiced', updatedAt: now });
  const customerEmail = String(contract.customerEmail || '');
  if (customerEmail) {
    await io.mailSend({
      from: 'billing@colocation.test',
      to: customerEmail,
      subject: 'Colocation invoice: ' + String(contract.code || contractId) + ' ' + period,
      text: 'Contract ' + String(contract.code || contractId) + ' (' + contractId + ')' + '\n'
        + 'Period: ' + period + '\n'
        + 'Batches: ' + batches + '\n'
        + 'Energy Wh: ' + energyWh + '\n'
        + 'Overage Wh: ' + overageWh + '\n'
        + 'Charge: ' + chargeCents + ' cents' + '\n',
    });
  }
  return { result: row };
}
