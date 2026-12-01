// SQL tiles plus the Python audit counters; a dead Python desk must not blank
// the administrator view, so the second half falls back to zero.
export async function stats(input, io) {
  const employees = await io.count('Employee', {});
  const runs = await io.count('PayRun', {});
  const paid = await io.count('PayRun', { where: { phase: 'paid' } });
  const blocked = await io.count('PayRun', { where: { phase: 'blocked' } });
  const payslips = await io.count('Payslip', {});
  const gross = await io.aggregate('PayRun', {
    field: 'grossCents',
    op: 'sum',
    where: { phase: 'paid' },
  });
  const net = await io.aggregate('PayRun', {
    field: 'netCents',
    op: 'sum',
    where: { phase: 'paid' },
  });

  let audit = { runs: 0, netCents: 0 };
  try {
    const answer = await io.remote('PayrollApi', 'audit', {});
    if (answer && Number(answer.status) < 400) {
      const body = answer.body == null ? answer : answer.body;
      audit = {
        runs: Number(body.runs || 0),
        netCents: Number(body.netCents || 0),
      };
    }
  } catch (error) {
    // The SQL half still answers when Python is down.
  }

  return {
    result: {
      employees,
      runs,
      paid,
      blocked,
      payslips,
      grossCents: Number(gross || 0),
      netCents: Number(net || 0),
      auditRuns: audit.runs,
      auditNetCents: audit.netCents,
    },
  };
}
