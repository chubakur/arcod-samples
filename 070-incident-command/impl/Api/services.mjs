export async function services(input, io) {
  const answer = await io.remote('LedgerApi', 'listServices', {});
  if (answer.status === 200 && Array.isArray(answer.body)) return { result: answer.body };
  throw new Error('ledger answered ' + answer.status);
}
