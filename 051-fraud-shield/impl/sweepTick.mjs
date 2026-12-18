import { runSweep } from './lib/sweep.mjs';

export async function sweepTick(input, io) {
  return { result: await runSweep(io, Date.now()) };
}
