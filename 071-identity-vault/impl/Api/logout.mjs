export async function logout(input, io) {
  const sessionId = String(input.sessionId || '');
  if (!sessionId) return { result: { revoked: false } };
  const revoked = await io.remove('Session', sessionId);
  return { result: { revoked: Boolean(revoked) } };
}
