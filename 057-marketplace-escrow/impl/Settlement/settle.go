// The Go half of the escrow split. A job body: the Node runtime publishes the
// paid order, this service computes the commission and publishes the result.
// The kv marker is written after the publish, so a crash between the two
// repeats the message — the Node consumer and the ledger ids absorb that.
func opSettle(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	orderId, _ := in["orderId"].(string)
	if orderId == "" {
		return nil, nil
	}
	if done, err := io.KV.Has("settle:" + orderId); err == nil && done {
		return nil, nil
	}

	amount := settleInt(in["amountCents"])
	feeBps := settleInt(in["feeBps"])
	if amount < 0 || feeBps < 0 || feeBps > 10000 {
		return nil, nil
	}
	fee := amount * feeBps / 10000
	payout := amount - fee

	if _, err := io.QueuePublish("payouts", map[string]any{
		"orderId":     orderId,
		"sellerId":    in["sellerId"],
		"buyerId":     in["buyerId"],
		"amountCents": amount,
		"feeCents":    fee,
		"payoutCents": payout,
	}); err != nil {
		return nil, err
	}
	if err := io.KV.Set("settle:"+orderId, "1", 0); err != nil {
		return nil, err
	}
	return nil, nil
}

// Job inputs arrive as JSON numbers (float64) or strings, depending on the
// producer; both spellings map to the same integer.
func settleInt(value any) int {
	switch v := value.(type) {
	case float64:
		return int(v)
	case int:
		return v
	case int64:
		return int(v)
	case string:
		n := 0
		for _, ch := range v {
			if ch < '0' || ch > '9' {
				continue
			}
			n = n*10 + int(ch-'0')
		}
		return n
	default:
		return 0
	}
}
