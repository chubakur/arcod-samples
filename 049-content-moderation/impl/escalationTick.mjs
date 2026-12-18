import { runSweep } from './lib/sweep.mjs';

export async function escalationTick(input, io) {
  return { result: await runSweep(io, Date.now()) };
}
