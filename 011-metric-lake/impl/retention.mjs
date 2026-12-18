import { runSweep } from './lib/retention.mjs';

// Scheduled by the runtime (cron 0 3 * * *); it also runs once on boot.
export async function retention(input, io) {
  return runSweep(io, 24);
}
