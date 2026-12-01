// One run per month. Gross = base * days / 22 + overtime at 1.5x the hourly
// rate (base / 160). Tax and social contributions are not computed here: the
// Python payroll desk owns the country tables and returns every payslip.
const RUN_MONTH = /^[0-9]{4}-(0[1-9]|1[0-2])$/;

export async function createRun(input, io) {
  const month = String(input.month || '').trim();
  if (!RUN_MONTH.test(month)) return { error: 'Invalid' };

  const existing = await io.find('PayRun', { where: { month }, limit: 1 });
  if (existing.items.length > 0) return { error: 'Conflict' };

  const employees = await io.find('Employee', { where: { active: true }, limit: 200 });
  const drafts = [];
  for (const employee of employees.items) {
    const sheets = await io.find('Timesheet', {
      where: { employeeId: employee.id, month },
      limit: 1,
    });
    const sheet = sheets.items[0];
    if (!sheet) continue;

    const base = Number(employee.baseSalaryCents);
    const days = Number(sheet.daysWorked);
    const overtime = Number(sheet.overtimeHours);
    const gross = Math.round((base * days) / 22) + Math.round((base * overtime * 3) / 320);
    if (gross < 0 || gross > 100000000) return { error: 'Invalid' };

    let answer;
    try {
      answer = await io.remote('PayrollApi', 'payslip', {
        grossCents: gross,
        country: employee.country,
      });
    } catch (error) {
      return { error: 'Unavailable' };
    }
    if (!answer || Number(answer.status) >= 400) return { error: 'Unavailable' };
    const body = answer.body == null ? answer : answer.body;
    const tax = Number(body.taxCents);
    const social = Number(body.socialCents);
    const net = Number(body.netCents);
    if (!Number.isInteger(tax) || !Number.isInteger(social) || !Number.isInteger(net)) {
      return { error: 'Unavailable' };
    }
    if (tax < 0 || social < 0 || net !== gross - tax - social) return { error: 'Unavailable' };
    drafts.push({ employee, gross, tax, social, net });
  }
  if (drafts.length === 0) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  let grossCents = 0;
  let taxCents = 0;
  let socialCents = 0;
  let netCents = 0;
  for (const draft of drafts) {
    grossCents += draft.gross;
    taxCents += draft.tax;
    socialCents += draft.social;
    netCents += draft.net;
  }

  const run = {
    id,
    month,
    createdBy: (await io.actor()).id,
    phase: 'draft',
    employeeCount: drafts.length,
    grossCents,
    taxCents,
    socialCents,
    netCents,
    createdAt: now,
  };
  await io.insert('PayRun', run);
  for (const draft of drafts) {
    await io.insert('Payslip', {
      id: await io.new(),
      runId: id,
      employeeId: draft.employee.id,
      employeeName: draft.employee.name,
      employeeEmail: draft.employee.email,
      username: draft.employee.username,
      iban: draft.employee.iban,
      grossCents: draft.gross,
      taxCents: draft.tax,
      socialCents: draft.social,
      netCents: draft.net,
    });
  }
  return { result: run };
}
