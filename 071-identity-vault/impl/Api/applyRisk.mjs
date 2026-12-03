export async function applyRisk(input, io) {
  const userId = String(input.userId || '');
  const score = Number(input.score || 0);
  if (!userId) return { result: true };
  const user = await io.fetch('User', userId);
  if (!user) return { result: true };
  await io.update('User', userId, { riskScore: score, status: score >= 70 ? 'review' : user.status });
  if (score >= 70) {
    await io.mailSend({
      from: 'no-reply@vault.local',
      to: user.email,
      subject: 'Security alert for ' + user.email,
      text: 'A login at ' + String(input.at || '') + ' scored ' + score + '/100. Review the sessions and change the password if this was not you.',
    });
  }
  return { result: true };
}
