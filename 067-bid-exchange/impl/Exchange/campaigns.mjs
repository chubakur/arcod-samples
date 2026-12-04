// The advertiser sees their own campaigns; the operator sees all of them.
export async function campaigns(input, io) {
  const actor = await io.actor();
  const page = actor.admin
    ? await io.find('Campaign', { order: 'createdAt desc', limit: 100 })
    : await io.find('Campaign', { where: { advertiserId: actor.id }, order: 'createdAt desc', limit: 100 });
  return { result: page.items || [] };
}
