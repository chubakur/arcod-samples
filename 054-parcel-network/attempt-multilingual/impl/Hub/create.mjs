export async function create(input, io) {
  const rec = { id: await io.new(), clientRef: String(input.clientRef), status: 'created', codCents: Number(input.codCents), createdAt: new Date().toISOString() };
  await io.insert('Parcel', rec);
  return { result: rec };
}
