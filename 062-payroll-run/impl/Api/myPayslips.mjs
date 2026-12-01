// An employee without a record simply sees an empty list: the account may be
// newer than the payroll register.
export async function myPayslips(input, io) {
  const actor = await io.actor();
  const found = await io.find('Employee', { where: { username: actor.name }, limit: 1 });
  const employee = found.items[0];
  if (!employee) return { result: [] };
  const slips = await io.find('Payslip', { where: { employeeId: employee.id }, limit: 100 });
  return { result: slips.items };
}
