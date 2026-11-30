export async function getAccount(input, io) {
  const id = String(input.id || '');
  const account = id ? await io.fetch('Account', id) : null;
  if (!account) return { error: 'NotFound' };
  return { result: account };
}
