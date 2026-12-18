import { enqueueActive } from './lib/poller.mjs';

// Runs by runtime schedule (every 300s) and once on boot.
export async function poller(input, io) {
  return { result: { queued: await enqueueActive(io) } };
}
