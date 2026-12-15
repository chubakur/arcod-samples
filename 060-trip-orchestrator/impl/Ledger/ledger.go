// The Go ledger reads the two counters the record consumer keeps per day.
func opLedger(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	day, _ := in["day"].(string)
	if day == "" {
		return map[string]any{"day": "", "payments": 0, "amountCents": 0}, nil
	}
	payments := int64(0)
	if raw, ok, err := io.KV.Get("pay:count:" + day); err == nil && ok {
		if value, conv := strconv.ParseInt(raw, 10, 64); conv == nil {
			payments = value
		}
	}
	amount := int64(0)
	if raw, ok, err := io.KV.Get("pay:amount:" + day); err == nil && ok {
		if value, conv := strconv.ParseInt(raw, 10, 64); conv == nil {
			amount = value
		}
	}
	return map[string]any{"day": day, "payments": payments, "amountCents": amount}, nil
}
