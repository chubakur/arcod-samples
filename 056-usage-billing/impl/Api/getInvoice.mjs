export async function getInvoice(input, io) {
  const id = String(input.id || '');
  const invoice = id ? await io.fetch('Invoice', id) : null;
  if (!invoice) return { error: 'NotFound' };
  return { result: invoice };
}
