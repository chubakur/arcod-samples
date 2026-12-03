export async function welcome(input, io) {
  const email = String(input.email || '');
  const name = String(input.name || 'there');
  if (!email) return { result: true };
  await io.mailSend({
    from: 'no-reply@vault.local',
    to: email,
    subject: 'Welcome to IdentityVault',
    text: 'Hello ' + name + ',\n\nYour account is ready. Passwords are stored as a salted scrypt record and never leave the service.',
  });
  return { result: true };
}
