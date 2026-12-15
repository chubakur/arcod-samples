// A direct quote, so the split can be checked without a queue round trip.
// The formula is the one the consumer uses: integer cents, commission floored.
func opQuote(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	amount := quoteInt(in["amountCents"])
	feeBps := quoteInt(in["feeBps"])
	if amount < 0 {
		amount = 0
	}
	if feeBps < 0 {
		feeBps = 0
	}
	if feeBps > 10000 {
		feeBps = 10000
	}
	fee := amount * feeBps / 10000
	return map[string]any{
		"feeCents":    fee,
		"payoutCents": amount - fee,
	}, nil
}

func quoteInt(value any) int {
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
