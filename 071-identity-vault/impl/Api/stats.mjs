export async function stats(input, io) {
  const users = await io.count('User', {});
  const sessions = await io.count('Session', {});
  const logins = await io.count('LoginEvent', { where: { outcome: 'ok' } });
  const failures = await io.count('LoginEvent', { where: { outcome: 'failed' } });
  const highRisk = await io.count('User', { where: { status: 'review' } });
  return { result: { users, sessions, logins, failures, highRisk } };
}
