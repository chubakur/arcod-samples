// The browser sends base64 in JSON; the body decodes it before the object
// store sees it. Bytes travel byte-for-byte, the size is the decoded length.
export async function uploadMedia(input, io) {
  const actor = await io.actor();
  const productId = String(input.productId || '');
  const name = String(input.name || '').trim();
  const contentType = String(input.contentType || '').trim().toLowerCase();
  const encoded = String(input.contentBase64 || '');
  if (!name || name.length > 160 || name.indexOf('..') >= 0) return { error: 'Invalid' };
  if (contentType !== 'image/png' && contentType !== 'image/jpeg') return { error: 'Invalid' };
  if (!encoded || encoded.length > 400000) return { error: 'Invalid' };

  const product = await io.fetch('Product', productId);
  if (!product) return { error: 'NotFound' };
  if (product.vendorId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  let bytes;
  try {
    bytes = Buffer.from(encoded, 'base64');
  } catch (error) {
    return { error: 'Invalid' };
  }
  if (!bytes || bytes.length < 8 || bytes.length > 300000) return { error: 'Invalid' };

  const now = new Date().toISOString();
  const id = await io.new();
  const extension = contentType === 'image/png' ? 'png' : 'jpg';
  const key = 'media/' + productId + '/' + id + '.' + extension;
  await io.blobPutBytes(key, bytes, contentType);

  const row = {
    id,
    productId,
    name,
    contentType,
    size: bytes.length,
    blobKey: key,
    sha256: '',
    width: 0,
    height: 0,
    phase: 'uploaded',
    createdAt: now,
  };
  await io.insert('Media', row);
  await io.update('Product', productId, {
    mediaCount: Number(product.mediaCount || 0) + 1,
    updatedAt: now,
  });
  await io.queuePublish('media_uploaded', {
    mediaId: id,
    productId,
    key,
    contentType,
    name,
  });
  return { result: { id, phase: 'uploaded', queued: true } };
}
