import { runSweep } from './lib/sweep.mjs';

export async function sweep(input, io) {
  const parsed = input.now ? Date.parse(String(input.now)) : Date.now();
  if (!Number.isFinite(parsed)) return { result: { breached: 0, escalated: 0 } };
  return { result: await runSweep(io, parsed) };
}
