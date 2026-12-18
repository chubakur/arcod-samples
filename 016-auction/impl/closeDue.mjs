import { runClose } from './lib/closer.mjs';

export async function closeDue(input, io) {
  return { result: await runClose(io) };
}
