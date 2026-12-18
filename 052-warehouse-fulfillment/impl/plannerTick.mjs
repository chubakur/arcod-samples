import { runPlanner } from './lib/planner.mjs';

export async function plannerTick(input, io) {
  return { result: await runPlanner(io, Date.now()) };
}
