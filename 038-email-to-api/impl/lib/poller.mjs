// Queue one ingest job per active mailbox. The expensive work (provider pull,
// S3, rows) stays in the ingest consumer.
export async function enqueueActive(io) {
  const page = await io.find('Mailbox', { where: { active: true }, limit: 200 });
  let queued = 0;
  for (const mailbox of page.items || []) {
    await io.queuePublish('ingest', { mailboxId: mailbox.id });
    queued += 1;
  }
  return queued;
}
