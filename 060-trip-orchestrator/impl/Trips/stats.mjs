// The administrator money tile: SQL counts and the sum of confirmed trips,
// plus the Go ledger's settled counters for today.
export async function stats(input, io) {
  const now = new Date().toISOString();
  const day = now.slice(0, 10);

  const trips = await io.count('Trip', {});
  const confirmed = await io.count('Trip', { where: { status: 'confirmed' } });
  const failed = await io.count('Trip', { where: { status: 'failed' } });
  const revenue = await io.aggregate('Trip', {
    field: 'amountCents',
    op: 'sum',
    where: { status: 'confirmed' },
  });

  let ledger = { payments: 0, amountCents: 0 };
  try {
    const answer = await io.remote('LedgerApi', 'ledger', { day });
    if (answer && Number(answer.status) < 400) {
      const body = answer.body == null ? answer : answer.body;
      ledger = { payments: Number(body.payments || 0), amountCents: Number(body.amountCents || 0) };
    }
  } catch (error) {
    // The SQL tile still answers when the ledger is down.
  }

  return {
    result: {
      trips,
      confirmed,
      failed,
      revenueCents: Number(revenue || 0),
      settledPayments: ledger.payments,
      settledCents: ledger.amountCents,
    },
  };
}
