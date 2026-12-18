export async function stats(input, io) {
  const count = (status) => io.count('Video', { where: { status } });
  const total = await io.count('Video', { where: {} });
  const sourceBytes = await io.aggregate('Video', { field: 'sourceBytes', op: 'sum', where: {} });
  return {
    result: {
      total: Number(total || 0),
      ready: Number((await count('ready')) || 0),
      failed: Number((await count('failed')) || 0),
      transcoding: Number((await count('transcoding')) || 0),
      sourceBytes: Number(sourceBytes || 0),
    },
  };
}
