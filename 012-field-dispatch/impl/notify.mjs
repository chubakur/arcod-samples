// Second consumer: the customer hears about the closed ticket by mail.
export async function notify(input, io) {
  const id = String(input.ticketId || '');
  if (!id) return { result: false };

  const ticket = await io.fetch('Ticket', id);
  if (!ticket) return { result: false };

  await io.mailSend({
    from: 'dispatch@field.test',
    to: String(ticket.email),
    subject: 'Ticket ' + ticket.code + ' closed',
    text: 'Work ' + ticket.code + ' is closed: ' + String(ticket.note || ''),
  });
  return { result: true };
}
