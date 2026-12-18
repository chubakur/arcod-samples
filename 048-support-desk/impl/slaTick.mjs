import { runSweep } from './lib/sweep.mjs';

export async function slaTick(input, io) {
  return { result: await runSweep(io, Date.now()) };
}
