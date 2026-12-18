import { runSweep } from './lib/sweep.mjs';

// Runs by runtime schedule (every 300s) and once on boot.
export async function sweeper(input, io) {
  return { result: await runSweep(io) };
}
