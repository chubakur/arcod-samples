export async function stats(input, io) {
  const products = await io.count('Product', {});
  const published = await io.count('Product', { where: { phase: 'published' } });
  const variants = await io.count('Variant', {});
  const mediaRows = await io.count('Media', {});
  const audited = await io.count('Audit', {});
  const flagged = await io.count('Audit', { where: { flagged: true } });
  return { result: { products, published, variants, media: mediaRows, audited, flagged } };
}
