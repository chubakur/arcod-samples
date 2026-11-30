// The public catalogue. Offers are rows, so the order is the store's.
export async function offers(input, io) {
  const page = await io.find('Offer', { order: 'destination' });
  return { result: page.items };
}
