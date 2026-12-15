// The only SQL writer settles a verdict. The pending -> validating/rejecting
// updateWhere is the fence: a redelivery sees zero updated rows and skips.
// Money moves atomically with balanceCents >= amount; every third reserved
// charge per advertiser is finalised immediately. ClickHouse gets valid events
// with an idempotency key; mail leaves for fraud or a budget below 10%.
function settleRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function settleEvent(input, io) {
  const eventId = String(input.eventId || '').trim();
  if (!eventId) return { ok: false, reason: 'missing_event' };
  const valid = Number(input.valid || 0) === 1;
  const reasons = String(input.reasons || '');
  const now = new Date().toISOString();

  const row = await io.fetch('Event', eventId);
  if (!row) return { ok: false, reason: 'event_missing' };

  const fenced = await io.updateWhere('Event', { id: eventId, state: 'pending' }, {
    state: valid ? 'validating' : 'rejecting',
    updatedAt: now,
  });
  if (!fenced || Number(fenced.updated) <= 0) return { ok: true, skipped: true };

  const campaignId = String(row.campaignId || '');
  const campaign = await io.fetch('Campaign', campaignId);
  const campaignName = campaign ? String(campaign.name || '') : '';
  const advertiserEmail = campaign ? String(campaign.advertiserEmail || '') : '';

  if (!valid) {
    await io.update('Event', eventId, { state: 'fraud', valid: false, reasons, updatedAt: now });
    if (advertiserEmail) {
      await io.mailSend({
        from: 'antifraud@rtb-exchange.test',
        to: advertiserEmail,
        subject: 'Fraud alert: ' + (campaignName || campaignId),
        text: 'Event ' + eventId + ' (' + String(row.kind || '') + ' on auction '
          + String(row.auctionId || '') + ') was rejected by antifraud.'
          + String.fromCharCode(10) + 'Reasons: ' + reasons + String.fromCharCode(10),
      });
    }
    return { ok: true, state: 'fraud', eventId };
  }

  const kind = String(row.kind || '');
  const amount = kind === 'impression' ? Number(row.priceCents || 0) : 0;
  const advertiserId = String(row.advertiserId || '');
  let chargeState = 'none';
  let metricPrice = 0;

  if (amount > 0) {
    const existing = settleRowsOf(await io.find('Charge', { where: { eventId }, limit: 1 }));
    if (existing.length === 0) {
      const moved = await io.updateWhere('Advertiser', {
        id: advertiserId,
        balanceCents: { gte: amount },
      }, {
        balanceCents: { inc: -amount },
        reservedCents: { inc: amount },
        updatedAt: now,
      });
      const reservedOk = Boolean(moved && Number(moved.updated) > 0);
      chargeState = reservedOk ? 'reserved' : 'declined';
      await io.insert('Charge', {
        id: 'chg-' + eventId,
        eventId,
        auctionId: String(row.auctionId || ''),
        campaignId,
        advertiserId,
        amountCents: amount,
        day: String(row.day || ''),
        state: chargeState,
        createdAt: now,
      });
      if (reservedOk) {
        metricPrice = amount;
        await io.updateWhere('Campaign', { id: campaignId }, {
          spentCents: { inc: amount },
          updatedAt: now,
        });
        const fresh = await io.fetch('Campaign', campaignId);
        if (fresh) {
          const budget = Number(fresh.dailyBudgetCents || 0);
          const spent = Number(fresh.spentCents || 0);
          const remaining = budget - spent;
          if (budget > 0 && !fresh.lowBudgetAlerted && remaining * 10 < budget) {
            const flagged = await io.updateWhere('Campaign', {
              id: campaignId,
              lowBudgetAlerted: false,
            }, { lowBudgetAlerted: true, updatedAt: now });
            if (flagged && Number(flagged.updated) > 0) {
              await io.mailSend({
                from: 'billing@rtb-exchange.test',
                to: advertiserEmail || 'advertiser@rtb-exchange.test',
                subject: 'Low budget: ' + campaignName,
                text: 'Campaign ' + campaignName + ' has ' + remaining + ' of ' + budget
                  + ' cents left today.' + String.fromCharCode(10),
              });
            }
          }
        }
        const reservedCount = await io.count('Charge', { where: { advertiserId, state: 'reserved' } });
        if (Number(reservedCount || 0) >= 3) {
          const pending = settleRowsOf(await io.find('Charge', {
            where: { advertiserId, state: 'reserved' },
            limit: 500,
          }));
          for (const charge of pending) {
            const settled = await io.updateWhere('Charge', {
              id: String(charge.id),
              state: 'reserved',
            }, { state: 'settled', settledAt: now });
            if (settled && Number(settled.updated) > 0) {
              await io.updateWhere('Advertiser', { id: advertiserId }, {
                reservedCents: { inc: -Number(charge.amountCents || 0) },
                updatedAt: now,
              });
              await io.updateWhere('Event', { id: String(charge.eventId) }, {
                chargeState: 'settled',
                updatedAt: now,
              });
            }
          }
        }
      }
    } else {
      chargeState = String(existing[0].state || '');
    }
  }

  await io.update('Event', eventId, {
    state: 'valid',
    valid: true,
    reasons: '',
    amountCents: amount,
    chargeState,
    updatedAt: now,
  });

  await io.olapAppend('AdMetric', {
    id: eventId,
    eventId,
    auctionId: String(row.auctionId || ''),
    campaignId,
    advertiserId,
    kind,
    priceCents: metricPrice,
    userId: String(row.userId || ''),
    placement: String(row.placement || ''),
    occurredAt: String(row.occurredAt || now),
  }, { idempotencyKey: 'ad-event:' + eventId });

  return { ok: true, state: 'valid', eventId, chargeState };
}
