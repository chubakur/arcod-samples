export async function media(input, io) {
  const productId = String(input.productId || '');
  const page = await io.find('Media', { where: { productId }, order: 'createdAt asc', limit: 100 });
  return { result: page.items || [] };
}
