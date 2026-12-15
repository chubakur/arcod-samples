// The Go consumer keeps one counter pair per day. INCRBY is one Redis step,
// so two replicas counting at once do not lose a payment.
func opRecord(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	day, _ := in["day"].(string)
	amount := int64(0)
	switch value := in["amountCents"].(type) {
	case float64:
		amount = int64(value)
	case int64:
		amount = value
	case int:
		amount = int64(value)
	case string:
		if parsed, err := strconv.ParseInt(value, 10, 64); err == nil {
			amount = parsed
		}
	}
	if day == "" || amount <= 0 {
		return nil, nil
	}
	if _, err := io.KV.Incr("pay:count:"+day, 1); err != nil {
		return nil, err
	}
	if _, err := io.KV.Incr("pay:amount:"+day, amount); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}
