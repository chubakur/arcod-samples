export async function stats(input, io) {
  const count = (where) => io.count('Event', { where });
  return {
    result: {
      received: Number((await count({})) || 0),
      pending: Number((await count({ status: 'pending' })) || 0),
      retrying: Number((await count({ status: 'retrying' })) || 0),
      delivered: Number((await count({ status: 'delivered' })) || 0),
      dead: Number((await count({ status: 'dead' })) || 0),
    },
  };
}
