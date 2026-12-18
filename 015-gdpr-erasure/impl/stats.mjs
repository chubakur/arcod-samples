export async function stats(input, io) {
  const count = (state) => io.count('ErasureRequest', { where: { state } });
  const total = await io.count('ErasureRequest', { where: {} });
  const rowsErased = await io.aggregate('ErasureRequest', { field: 'rowsDeleted', op: 'sum', where: {} });
  return {
    result: {
      total: Number(total || 0),
      pending: Number((await count('pending')) || 0),
      erasing: Number((await count('erasing')) || 0),
      erased: Number((await count('erased')) || 0),
      certified: Number((await count('certified')) || 0),
      failed: Number((await count('failed')) || 0),
      rowsErased: Number(rowsErased || 0),
    },
  };
}
