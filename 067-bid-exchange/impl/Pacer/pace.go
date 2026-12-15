// The pacing ledger: two raw Redis counters per campaign, bumped on every won
// auction. The budget check is against the counter, not SQL, so the decision is
// taken once per message and the number is readable with GET.
func opPace(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	campaignID := textValue(in["campaignId"])
	if campaignID == "" {
		return map[string]any{"skipped": true}, nil
	}
	price := int64(numberValue(in["priceCents"]))
	budget := int64(numberValue(in["dailyBudgetCents"]))

	spent, err := io.KV.Incr("pace:spend:"+campaignID, price)
	if err != nil {
		return nil, err
	}
	wins, err := io.KV.Incr("pace:wins:"+campaignID, 1)
	if err != nil {
		return nil, err
	}
	at := textValue(in["at"])
	if at != "" {
		if err := io.KV.Set("pace:last:"+campaignID, at, 24*time.Hour); err != nil {
			return nil, err
		}
	}

	if budget > 0 && spent >= budget {
		if _, err := io.QueuePublish("budget_exhausted", map[string]any{
			"campaignId":       campaignID,
			"advertiserId":     textValue(in["advertiserId"]),
			"spentCents":       spent,
			"dailyBudgetCents": budget,
		}); err != nil {
			return nil, err
		}
	}
	return map[string]any{"spentCents": spent, "wins": wins}, nil
}

func textValue(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func numberValue(value any) float64 {
	switch typed := value.(type) {
	case float64:
		return typed
	case int:
		return float64(typed)
	case int64:
		return float64(typed)
	case json.Number:
		parsed, err := typed.Float64()
		if err == nil {
			return parsed
		}
	}
	return 0
}
