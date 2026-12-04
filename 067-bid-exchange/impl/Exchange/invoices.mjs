// The advertiser's own invoices; the operator's view is the whole ledger.
export async function invoices(input, io) {
  const actor = await io.actor();
  const page = actor.admin
    ? await io.find('Invoice', { order: 'createdAt desc', limit: 100 })
    : await io.find('Invoice', { where: { advertiserId: actor.id }, order: 'createdAt desc', limit: 100 });
  return { result: page.items || [] };
}
