import { runSweep } from './lib/sweep.mjs';

// Runs by runtime schedule (every 60s) and once on boot.
export async function slaTick(input, io) {
  return { result: await runSweep(io, Date.now()) };
}
