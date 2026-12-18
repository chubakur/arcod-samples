import { runClose } from './lib/closer.mjs';

// Scheduled by the runtime (every 30s) and once on boot.
export async function closer(input, io) {
  return { result: await runClose(io) };
}
