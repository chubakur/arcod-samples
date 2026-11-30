// Dead letters of all three topics. A non-empty list means a consumer spent its
// retries; the smoke run requires an empty list.
export async function dead(input, io) {
  const rows = [];
  for (const topic of ['charge', 'settle', 'payouts']) {
    const items = await io.queueDead(topic);
    for (const item of items || []) {
      const payload = item && item.payload ? item.payload : {};
      rows.push(topic + ' ' + String(payload.orderId || payload) + ' :: ' + String((item && item.lastError) || 'unknown'));
    }
  }
  return { result: rows };
}
