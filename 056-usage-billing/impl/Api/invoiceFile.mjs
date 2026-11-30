// The invoice body is written by settlePeriod; this op is the byte download,
// not a JSON wrapper around the text.
export async function invoiceFile(input, io) {
  const id = String(input.id || '');
  const invoice = id ? await io.fetch('Invoice', id) : null;
  if (!invoice || !invoice.key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(invoice.key);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}
