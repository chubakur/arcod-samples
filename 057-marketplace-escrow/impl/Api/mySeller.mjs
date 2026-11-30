// The profile row is the seller's capability: every listing operation reads it
// instead of trusting a role in the token.
export async function mySeller(input, io) {
  const actor = await io.actor();
  const page = await io.find('Seller', { where: { userId: actor.id }, limit: 1 });
  const seller = (page.items || [])[0];
  if (!seller) return { error: 'NotFound' };
  return { result: seller };
}
