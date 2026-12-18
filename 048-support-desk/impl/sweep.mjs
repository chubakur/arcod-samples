import { runSweep } from './lib/sweep.mjs';

export async function sweep(input, io) {
  const at = input.now ? Date.parse(String(input.now)) : Date.now();
  if (!Number.isFinite(at)) return { result: { breached: 0 } };
  return { result: await runSweep(io, at) };
}
