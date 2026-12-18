// Consumer #2: decide what a declined charge means. Below the limit it
// re-arms the charge, at the limit it parks the subscription.
const DUNNING_MAX_ATTEMPTS = 3;
// Dunning cadence: in production this is days (1, 3, 7); the sample keeps the
// same policy compressed to seconds so smoke can watch the retries.

export async function dunning(input, io) {
  const id = String(input.invoiceId || (input.dunning && input.dunning.invoiceId) || '');
  const attempt = Number(input.attempt || (input.dunning && input.dunning.attempt) || 1);
  if (!id) return { result: false };

  const inv = await io.fetch('Invoice', id);
  if (!inv) return { result: false };
  if (inv.status === 'paid' || inv.status === 'failed') return { result: true };

  if (attempt < DUNNING_MAX_ATTEMPTS) {
    const delays = [0, 2, 4];
    await io.queuePublishLater('charge', { invoiceId: id, attempt: attempt + 1 }, delays[attempt] ?? 4);
    return { result: true };
  }

  await io.update('Invoice', id, { status: 'failed', attempts: attempt });
  const sub = await io.fetch('Subscription', inv.subscriptionId);
  if (sub) {
    await io.update('Subscription', sub.id, { status: 'past_due', attempts: attempt });
    // The last attempt failed, so the customer is told once. A retried job
    // mails again — at-most-once per call — and past_due is already the state,
    // so the body keeps the attempt that first reached the limit in the text.
    await io.mailSend({
      from: 'billing@arcod.test',
      to: sub.email,
      subject: 'Subscription ' + sub.planCode + ' is past due',
      text: 'We could not charge your card after ' + attempt + ' attempts. Update the card to keep ' + sub.planCode + '.',
    });
  }
  return { result: true };
}
