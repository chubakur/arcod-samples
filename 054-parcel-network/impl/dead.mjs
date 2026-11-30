// The capability declares io.dead; the older spelling io.queueDead still works.
export async function dead(input, io) {
  return { result: await io.dead('scan') };
}
