// Adds a stock lot with its DataMatrix marking code and refreshes the S3
// stock snapshot that Go Labeler reads for this branch and drug.
function stockRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

async function refreshStockSnapshot(io, branchId, branchCode, drugSku) {
  const found = await io.find('StockLot', { where: { branchId, drugSku }, limit: 500 });
  const lots = stockRowsOf(found)
    .filter((lot) => String(lot.state || '') === 'available' && Number(lot.qty || 0) > 0)
    .sort((a, b) => String(a.expiresOn || '').localeCompare(String(b.expiresOn || ''))
      || String(a.batchNo || '').localeCompare(String(b.batchNo || '')))
    .map((lot) => ({
      id: String(lot.id || ''),
      branchId,
      branchCode,
      batchNo: String(lot.batchNo || ''),
      markingCode: String(lot.markingCode || ''),
      gtin: String(lot.gtin || ''),
      expiresOn: String(lot.expiresOn || ''),
      qty: Number(lot.qty || 0),
      state: String(lot.state || ''),
    }));
  await io.blobPut('stock/' + branchId + '/' + drugSku + '.json', JSON.stringify(lots), 'application/json');
}

export async function addStock(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('pharmacist')) return { error: 'Forbidden' };
  const branchId = String(input.branchId || '').trim();
  const drugSku = String(input.drugSku || '').trim().toUpperCase();
  const batchNo = String(input.batchNo || '').trim().toUpperCase();
  const markingCode = String(input.markingCode || '').trim();
  const expiresOn = String(input.expiresOn || '').trim();
  const qty = Number(input.qty);
  if (!branchId || !drugSku) return { error: 'Invalid' };
  if (!/^[A-Z0-9][A-Z0-9-]{2,23}$/.test(batchNo)) return { error: 'Invalid' };
  if (!/^[0-9A-Z]{20,48}$/.test(markingCode)) return { error: 'Invalid' };
  if (!/^\d{4}-\d{2}-\d{2}$/.test(expiresOn)) return { error: 'Invalid' };
  if (!Number.isInteger(qty) || qty < 1 || qty > 1000) return { error: 'Invalid' };
  const branch = await io.fetch('Branch', branchId);
  if (!branch) return { error: 'NotFound' };
  const drugFound = await io.find('Drug', { where: { sku: drugSku }, limit: 1 });
  const drugs = stockRowsOf(drugFound);
  if (drugs.length === 0) return { error: 'NotFound' };
  const drug = drugs[0];
  const dupFound = await io.find('StockLot', { where: { markingCode }, limit: 1 });
  if (stockRowsOf(dupFound).length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    branchId,
    branchCode: String(branch.code || ''),
    drugSku,
    batchNo,
    markingCode,
    gtin: String(drug.gtin || ''),
    expiresOn,
    qty,
    state: 'available',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('StockLot', row);
  await refreshStockSnapshot(io, branchId, String(branch.code || ''), drugSku);
  return { result: row };
}
