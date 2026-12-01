// The Python normalizer owns the parsing; this consumer only records its answer
// on the row the bank webhook created.
export async function applyNormalized(input, io) {
  const txId = String(input.txId || '');
  if (!txId) return { result: { skipped: true } };
  const tx = await io.fetch('BankTx', txId);
  if (!tx) return { result: { skipped: true } };
  if (tx.phase === 'matched') return { result: { skipped: true } };

  await io.update('BankTx', txId, {
    normalizedRef: String(input.normalizedRef || ''),
    feeCents: Number(input.feeCents || 0),
    riskScore: Number(input.riskScore || 0),
    flags: String(input.flags || ''),
    phase: 'normalized',
  });
  return { result: { ok: true } };
}
