// Python audited the snapshot; the row and the flag are SQL facts. A flagged
// margin writes one letter to the vendor.
export async function finalizeAudit(input, io) {
  const productId = String(input.productId || '');
  const product = await io.fetch('Product', productId);
  if (!product) return { result: { stored: false } };
  const flagged = Boolean(input.flagged);
  const row = {
    id: await io.new(),
    productId,
    marginBps: Number(input.marginBps || 0),
    flagged,
    reportKey: String(input.auditKey || ''),
    createdAt: String(input.at || new Date().toISOString()),
  };
  await io.insert('Audit', row);
  await io.update('Product', productId, {
    auditKey: row.reportKey,
    auditFlagged: flagged,
    updatedAt: row.createdAt,
  });
  if (flagged) {
    await io.mailSend({
      from: 'catalog@catalog.test',
      to: String(product.vendorEmail || 'vendor@catalog.test'),
      subject: 'Margin alert: ' + product.title,
      text: 'The margin audit flagged "' + product.title + '" at ' + row.marginBps + ' bps.' + String.fromCharCode(10)
        + 'Report: ' + row.reportKey + String.fromCharCode(10),
    });
  }
  return { result: { stored: true, flagged } };
}
